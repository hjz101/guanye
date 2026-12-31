import CryptoKit
import Foundation
import JavaScriptCore
import SwiftSoup

extension LegadoJSSandbox {
    private final class JsoupHandleStore {
        private let maxHandles = 2048
        private var nextID: Int = 1
        private var elements: [Int: Element] = [:]
        private var order: [Int] = []
        private var head: Int = 0

        func store(_ element: Element) -> Int {
            let id = nextID
            nextID &+= 1
            elements[id] = element
            order.append(id)
            if elements.count > maxHandles {
                while elements.count > maxHandles, head < order.count {
                    let evicted = order[head]
                    head += 1
                    elements.removeValue(forKey: evicted)
                }
                if head > 512 && head * 2 >= order.count {
                    order.removeFirst(head)
                    head = 0
                }
            }
            return id
        }

        func element(for id: Int) -> Element? {
            elements[id]
        }
    }

    final class Runtime {
        private let context: JSContext
        private let initialBaseUrl: String
        private var jsExceptionMessage: String?
        private var activeContent: String = ""
        private var activeBaseUrl: String
        private let jsoupStore = JsoupHandleStore()

        init(config: LegadoJSContextConfig, extraPrelude: String? = nil) throws {
            guard let context = JSContext() else {
                throw BookProviderError.parseError("无法创建 JavaScriptCore 执行环境")
            }
            self.context = context
            self.initialBaseUrl = config.baseUrl
            self.activeBaseUrl = config.baseUrl

            context.exceptionHandler = { [weak self] _, exception in
                self?.jsExceptionMessage = exception?.toString() ?? "JS 执行异常"
            }

            let sourceKey = config.source?.bookSourceUrl ?? config.baseUrl
            let sourceHeader: String? = {
                if let preResolved = config.resolvedHeaderJSON {
                    return preResolved.isEmpty ? nil : preResolved
                }
                return LegadoJSSandbox.resolveSourceHeaderJSONSync(source: config.source, store: config.store, session: config.session)
            }()
            let bookKey = config.book?.bookUrl.isEmpty == false ? config.book!.bookUrl : "\(sourceKey)::\(config.book?.name ?? "")"

            // 1. Bind primitive globals (including `speakText` & numeric `speakSpeed` for Legado httpTTS)
            context.setObject(config.baseUrl, forKeyedSubscript: "baseUrl" as NSString)
            context.setObject(config.keyword, forKeyedSubscript: "key" as NSString)
            context.setObject(config.page, forKeyedSubscript: "page" as NSString)
            context.setObject(config.speakText, forKeyedSubscript: "speakText" as NSString)
            context.setObject(config.speakSpeed, forKeyedSubscript: "speakSpeed" as NSString)

            // 2. Bind `java` bridge
            let ajaxFn: @convention(block) (String) -> String = { urlSpec in
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: urlSpec,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: config.source?.enabledCookieJar ?? false,
                        concurrentRate: config.source?.concurrentRate
                    )
                    return resp.body
                } catch {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[ajax error] \(error.localizedDescription)") }
                    return ""
                }
            }

            let makeResponseBridge: (LegadoHTTPResponse?) -> [String: Any] = { resp in
                let bodyFn: @convention(block) () -> String = { resp?.body ?? "" }
                let urlFn: @convention(block) () -> String = { resp?.finalURL ?? "" }
                let codeFn: @convention(block) () -> Int = { resp?.statusCode ?? 0 }
                let headerFn: @convention(block) (String) -> String = { k in
                    resp?.headers[k.lowercased()] ?? ""
                }
                let headersFn: @convention(block) (JSValue?) -> Any = { nameVal in
                    let name = LegadoJSSandbox.jsValueToString(nameVal).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if name.isEmpty {
                        return resp?.headers ?? [:]
                    }
                    let list: [String]
                    if name == "set-cookie" {
                        list = resp?.setCookies ?? []
                    } else if let v = resp?.headers[name], !v.isEmpty {
                        list = [v]
                    } else {
                        list = []
                    }
                    let toArrayFn: @convention(block) () -> [String] = { list }
                    let getItemFn: @convention(block) (Int) -> String = { idx in
                        (idx >= 0 && idx < list.count) ? list[idx] : ""
                    }
                    let sizeFn: @convention(block) () -> Int = { list.count }
                    return [
                        "toArray": toArrayFn,
                        "get": getItemFn,
                        "size": sizeFn,
                        "length": list.count
                    ] as [String: Any]
                }
                let cookiesFn: @convention(block) () -> [String: Any] = {
                    let map = resp?.cookieMap ?? [:]
                    let keys = Array(map.keys)
                    let getCookieKeyFn: @convention(block) (String) -> String = { k in map[k] ?? "" }
                    let sizeFn: @convention(block) () -> Int = { map.count }
                    let isEmptyFn: @convention(block) () -> Bool = { map.isEmpty }
                    let keySetFn: @convention(block) () -> [String: Any] = {
                        let iteratorFn: @convention(block) () -> [String: Any] = {
                            var cursor = 0
                            let hasNextFn: @convention(block) () -> Bool = { cursor < keys.count }
                            let nextFn: @convention(block) () -> String = {
                                guard cursor < keys.count else { return "" }
                                let item = keys[cursor]
                                cursor += 1
                                return item
                            }
                            return ["hasNext": hasNextFn, "next": nextFn]
                        }
                        return ["iterator": iteratorFn, "size": sizeFn, "isEmpty": isEmptyFn]
                    }
                    var dict: [String: Any] = [
                        "get": getCookieKeyFn,
                        "keySet": keySetFn,
                        "size": sizeFn,
                        "isEmpty": isEmptyFn
                    ]
                    for (k, v) in map where dict[k] == nil {
                        dict[k] = v
                    }
                    return dict
                }
                return [
                    "body": bodyFn,
                    "url": urlFn,
                    "code": codeFn,
                    "header": headerFn,
                    "headers": headersFn,
                    "cookies": cookiesFn
                ]
            }

            let connectFn: @convention(block) (String, JSValue?, JSValue?) -> [String: Any] = { urlSpec, headersVal, timeoutVal in
                let hasExplicitHeaders = headersVal != nil && !(headersVal!.isUndefined) && !(headersVal!.isNull)
                let effectiveSpec: String
                if hasExplicitHeaders {
                    var optDict: [String: Any] = ["method": "GET"]
                    if let hObj = headersVal?.toObject() as? [String: Any], !hObj.isEmpty {
                        optDict["headers"] = hObj
                    } else if let hStr = headersVal?.toString(),
                              hStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                              let hData = hStr.data(using: .utf8),
                              let parsedH = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                        optDict["headers"] = parsedH
                    }
                    let optJSON = (try? JSONSerialization.data(withJSONObject: optDict))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                    effectiveSpec = "\(urlSpec),\(optJSON)"
                } else {
                    effectiveSpec = urlSpec
                }
                let timeoutSec: TimeInterval? = {
                    guard let timeoutVal, !timeoutVal.isUndefined, !timeoutVal.isNull else { return nil }
                    let raw = timeoutVal.toDouble()
                    guard raw.isFinite, raw > 0 else { return nil }
                    return raw > 100 ? (raw / 1000.0) : raw
                }()
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: effectiveSpec,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: hasExplicitHeaders ? nil : sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: hasExplicitHeaders ? false : (config.source?.enabledCookieJar ?? false),
                        concurrentRate: config.source?.concurrentRate,
                        includeLoginHeader: !hasExplicitHeaders,
                        timeoutOverride: timeoutSec
                    )
                    return makeResponseBridge(resp)
                } catch {
                    return makeResponseBridge(nil)
                }
            }

            let headFn: @convention(block) (String, JSValue?) -> [String: Any] = { url, headersVal in
                var optDict: [String: Any] = ["method": "HEAD"]
                let hasExplicitHeaders = headersVal != nil && !(headersVal!.isUndefined) && !(headersVal!.isNull)
                if let hObj = headersVal?.toObject() as? [String: Any], !hObj.isEmpty {
                    optDict["headers"] = hObj
                } else if let hStr = headersVal?.toString(),
                          hStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                          let hData = hStr.data(using: .utf8),
                          let parsedH = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                    optDict["headers"] = parsedH
                }
                let optJSON = (try? JSONSerialization.data(withJSONObject: optDict))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: "\(url),\(optJSON)",
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: hasExplicitHeaders ? nil : sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: hasExplicitHeaders ? false : (config.source?.enabledCookieJar ?? false),
                        concurrentRate: config.source?.concurrentRate,
                        includeLoginHeader: !hasExplicitHeaders
                    )
                    return makeResponseBridge(resp)
                } catch {
                    return makeResponseBridge(nil)
                }
            }

            let postFn: @convention(block) (String, JSValue?, JSValue?) -> [String: Any] = { url, bodyVal, headersVal in
                let bodyStr = LegadoJSSandbox.jsValueToString(bodyVal)
                var optDict: [String: Any] = ["method": "POST", "body": bodyStr]
                if let hObj = headersVal?.toObject() as? [String: Any], !hObj.isEmpty {
                    optDict["headers"] = hObj
                } else if let hStr = headersVal?.toString(),
                          hStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                          let hData = hStr.data(using: .utf8),
                          let parsedH = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                    optDict["headers"] = parsedH
                }
                let optJSON = (try? JSONSerialization.data(withJSONObject: optDict))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let spec = "\(url),\(optJSON)"
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: spec,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: config.source?.enabledCookieJar ?? false,
                        concurrentRate: config.source?.concurrentRate,
                        followRedirects: false
                    )
                    return makeResponseBridge(resp)
                } catch {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[post error] \(error.localizedDescription)") }
                    return makeResponseBridge(nil)
                }
            }
            let base64DecodeToBytesFn: @convention(block) (String) -> [Int] = { b64 in
                let cleaned = b64.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else { return [] }
                return data.map { Int($0) }
            }
            let s2tFn: @convention(block) (JSValue?) -> String = { val in
                LegadoJSSandbox.convertChineseScript(LegadoJSSandbox.jsValueToString(val), toTraditional: true)
            }
            let t2sFn: @convention(block) (JSValue?) -> String = { val in
                LegadoJSSandbox.convertChineseScript(LegadoJSSandbox.jsValueToString(val), toTraditional: false)
            }

            let putFn: @convention(block) (String, JSValue?) -> String = { k, v in
                let str = LegadoJSSandbox.jsValueToString(v)
                config.varBag.put(k, str)
                config.store.putSourceRuntimeVar(sourceKey: sourceKey, key: k, value: str)
                return str
            }
            let getFn: @convention(block) (String, JSValue?) -> Any = { k, headersVal in
                // Android Legado 3.0 overloads `java.get`:
                // - 2-arg `java.get(url, headers)` performs HTTP GET returning `StrResponse`
                // - 1-arg `java.get("http(s)://...")` performs HTTP GET with default headers
                // - 1-arg `java.get(key)` reads runtime variable
                if let headersVal, !headersVal.isUndefined, !headersVal.isNull {
                    var optDict: [String: Any] = ["method": "GET"]
                    if let hObj = headersVal.toObject() as? [String: Any], !hObj.isEmpty {
                        optDict["headers"] = hObj
                    } else if let hStr = headersVal.toString(),
                              hStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                              let hData = hStr.data(using: .utf8),
                              let parsedH = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                        optDict["headers"] = parsedH
                    }
                    let optJSON = (try? JSONSerialization.data(withJSONObject: optDict))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                    return connectFn("\(k),\(optJSON)", nil, nil)
                }
                let trimmedKey = k.trimmingCharacters(in: .whitespacesAndNewlines)
                let lowerKey = trimmedKey.lowercased()
                if lowerKey.hasPrefix("http://") || lowerKey.hasPrefix("https://") {
                    return connectFn(trimmedKey, nil, nil)
                }
                let local = config.varBag.get(k)
                if !local.isEmpty { return local }
                return config.store.getSourceRuntimeVar(sourceKey: sourceKey, key: k)
            }
            let logFn: @convention(block) (JSValue?) -> Void = { val in
                let msg = LegadoJSSandbox.jsValueToString(val)
                Task { @MainActor in LegadoUIBridge.shared.appendLog(msg) }
            }
            let toastFn: @convention(block) (JSValue?) -> Void = { val in
                let msg = LegadoJSSandbox.jsValueToString(val)
                Task { @MainActor in LegadoUIBridge.shared.showToast(msg, long: false, sourceKey: sourceKey) }
            }
            let longToastFn: @convention(block) (JSValue?) -> Void = { val in
                let msg = LegadoJSSandbox.jsValueToString(val)
                Task { @MainActor in LegadoUIBridge.shared.showToast(msg, long: true, sourceKey: sourceKey) }
            }
            let base64EncodeFn: @convention(block) (String) -> String = { text in
                Data(text.utf8).base64EncodedString()
            }
            let base64DecodeFn: @convention(block) (String) -> String = { b64 in
                let cleaned = b64.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                guard let data = Data(base64Encoded: cleaned) else { return "" }
                return String(data: data, encoding: .utf8) ?? ""
            }
            let hexDecodeFn: @convention(block) (String) -> String = { hex in
                LegadoJSSandbox.hexDecodeToString(hex)
            }
            let hexEncodeFn: @convention(block) (String) -> String = { text in
                Data(text.utf8).map { String(format: "%02x", $0) }.joined()
            }
            let md5Fn: @convention(block) (String) -> String = { text in
                let digest = Insecure.MD5.hash(data: Data(text.utf8))
                return digest.map { String(format: "%02x", $0) }.joined()
            }
            let md516Fn: @convention(block) (String) -> String = { text in
                let full = Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                let start = full.index(full.startIndex, offsetBy: 8)
                let end = full.index(start, offsetBy: 16)
                return String(full[start..<end])
            }
            let encodeURIFn: @convention(block) (String, JSValue?) -> String = { text, charsetVal in
                let cs = LegadoJSSandbox.jsValueToString(charsetVal)
                return LegadoJSSandbox.percentEncode(text, charset: cs)
            }
            let strToBytesFn: @convention(block) (String, JSValue?) -> [Int] = { text, charsetVal in
                let cs = LegadoJSSandbox.jsValueToString(charsetVal)
                return LegadoJSSandbox.encodeStringBytes(text, charset: cs.isEmpty ? "UTF-8" : cs)
            }
            let timeFormatFn: @convention(block) (Double) -> String = { ts in
                guard ts.isFinite else { return "" }
                let seconds = ts > 10_000_000_000 ? ts / 1000.0 : ts
                // Clamp before the Double -> time_t conversion: out-of-range values trap in Swift.
                // Keeping the value within time_t's safe range preserves localtime_r formatting.
                let clamped = max(-8_640_000_000_000_000, min(8_640_000_000_000_000, seconds))
                var t = time_t(clamped)
                var tmVal = tm()
                localtime_r(&t, &tmVal)
                return String(
                    format: "%04d-%02d-%02d %02d:%02d:%02d",
                    Int(tmVal.tm_year) + 1900,
                    Int(tmVal.tm_mon) + 1,
                    Int(tmVal.tm_mday),
                    Int(tmVal.tm_hour),
                    Int(tmVal.tm_min),
                    Int(tmVal.tm_sec)
                )
            }
            let deviceIDFn: @convention(block) () -> String = {
                config.store.deviceID
            }
            let getWebViewUAFn: @convention(block) () -> String = {
                LegadoNetwork.defaultUserAgent
            }
            let javaGetCookieFn: @convention(block) (String, JSValue?) -> String = { url, keyVal in
                // Explicit script-side cookie access stays source-scoped (including HttpOnly login sessions) regardless of HTTP cookie jar auto-capture.
                let key = LegadoJSSandbox.jsValueToString(keyVal)
                if !key.isEmpty {
                    return config.store.getCookieValue(for: url, key: key, sourceKey: sourceKey)
                }
                return config.store.getCookie(for: url, sourceKey: sourceKey)
            }
            let symmetricCryptoFn: @convention(block) (String, JSValue?, JSValue?) -> [String: Any] = { transformation, keyVal, ivVal in
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                let encryptFn: @convention(block) (JSValue?) -> String = { plainVal in
                    if let bytes = LegadoJSSandbox.jsBytesToData(plainVal) {
                        return LegadoJSSandbox.symmetricCryptData(bytes, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: false)
                    }
                    let plain = LegadoJSSandbox.jsValueToString(plainVal)
                    return LegadoJSSandbox.symmetricCryptBase64(input: plain, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: false)
                }
                let decryptFn: @convention(block) (JSValue?) -> String = { cipherVal in
                    if let bytes = LegadoJSSandbox.jsBytesToData(cipherVal) {
                        return LegadoJSSandbox.symmetricCryptData(bytes, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: true)
                    }
                    let cipher = LegadoJSSandbox.jsValueToString(cipherVal)
                    return LegadoJSSandbox.symmetricCryptBase64(input: cipher, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: true)
                }
                return [
                    "encrypt": encryptFn,
                    "encryptBase64": encryptFn,
                    "decrypt": decryptFn,
                    "decryptStr": decryptFn
                ]
            }
            let aesBase64DecodeToStringFn: @convention(block) (String, JSValue?, JSValue?, JSValue?) -> String = { b64, keyVal, transVal, ivVal in
                let rawTrans = LegadoJSSandbox.jsValueToString(transVal).trimmingCharacters(in: .whitespacesAndNewlines)
                let transformation = rawTrans.isEmpty ? "AES/ECB/PKCS5Padding" : rawTrans
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: b64,
                    keyData: keyData,
                    ivData: ivData,
                    transformation: transformation,
                    decrypt: true
                )
            }
            let aesBase64DecodeToByteArrayFn: @convention(block) (String, JSValue?, JSValue?, JSValue?) -> [Int] = { b64, keyVal, transVal, ivVal in
                let rawTrans = LegadoJSSandbox.jsValueToString(transVal).trimmingCharacters(in: .whitespacesAndNewlines)
                let transformation = rawTrans.isEmpty ? "AES/ECB/PKCS5Padding" : rawTrans
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                guard let cipher = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines), options: .ignoreUnknownCharacters),
                      let plain = LegadoJSSandbox.symmetricCryptRawBytes(
                          cipher,
                          keyData: keyData,
                          ivData: ivData,
                          transformation: transformation,
                          decrypt: true
                      ) else {
                    return []
                }
                return plain.map { Int($0) }
            }
            let aesDecodeToStringFn: @convention(block) (JSValue?, JSValue?, JSValue?, JSValue?) -> String = { inputVal, keyVal, transVal, ivVal in
                let rawTrans = LegadoJSSandbox.jsValueToString(transVal).trimmingCharacters(in: .whitespacesAndNewlines)
                let transformation = rawTrans.isEmpty ? "AES/ECB/PKCS5Padding" : rawTrans
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                if let bytes = LegadoJSSandbox.jsBytesToData(inputVal) {
                    return LegadoJSSandbox.symmetricCryptData(bytes, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: true)
                }
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: LegadoJSSandbox.jsValueToString(inputVal),
                    keyData: keyData,
                    ivData: ivData,
                    transformation: transformation,
                    decrypt: true
                )
            }
            let aesEncodeToBase64StringFn: @convention(block) (JSValue?, JSValue?, JSValue?, JSValue?) -> String = { plainVal, keyVal, transVal, ivVal in
                let rawTrans = LegadoJSSandbox.jsValueToString(transVal).trimmingCharacters(in: .whitespacesAndNewlines)
                let transformation = rawTrans.isEmpty ? "AES/ECB/PKCS5Padding" : rawTrans
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                if let bytes = LegadoJSSandbox.jsBytesToData(plainVal) {
                    return LegadoJSSandbox.symmetricCryptData(bytes, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: false)
                }
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: LegadoJSSandbox.jsValueToString(plainVal),
                    keyData: keyData,
                    ivData: ivData,
                    transformation: transformation,
                    decrypt: false
                )
            }
            let tripleDESEncodeFn: @convention(block) (JSValue?, JSValue?, JSValue?, JSValue?, JSValue?) -> String = { plainVal, keyVal, modeVal, paddingVal, ivVal in
                let mode = LegadoJSSandbox.jsValueToString(modeVal)
                let padding = LegadoJSSandbox.jsValueToString(paddingVal)
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                let m = mode.isEmpty ? "CBC" : mode
                let p = padding.isEmpty ? "PKCS5Padding" : padding
                if let bytes = LegadoJSSandbox.jsBytesToData(plainVal) {
                    return LegadoJSSandbox.symmetricCryptData(
                        bytes,
                        keyData: keyData,
                        ivData: ivData,
                        transformation: "DESede/\(m)/\(p)",
                        decrypt: false
                    )
                }
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: LegadoJSSandbox.jsValueToString(plainVal),
                    keyData: keyData,
                    ivData: ivData,
                    transformation: "DESede/\(m)/\(p)",
                    decrypt: false
                )
            }
            let tripleDESDecodeFn: @convention(block) (JSValue?, JSValue?, JSValue?, JSValue?, JSValue?) -> String = { cipherVal, keyVal, modeVal, paddingVal, ivVal in
                let mode = LegadoJSSandbox.jsValueToString(modeVal)
                let padding = LegadoJSSandbox.jsValueToString(paddingVal)
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                let m = mode.isEmpty ? "CBC" : mode
                let p = padding.isEmpty ? "PKCS5Padding" : padding
                if let bytes = LegadoJSSandbox.jsBytesToData(cipherVal) {
                    return LegadoJSSandbox.symmetricCryptData(
                        bytes,
                        keyData: keyData,
                        ivData: ivData,
                        transformation: "DESede/\(m)/\(p)",
                        decrypt: true
                    )
                }
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: LegadoJSSandbox.jsValueToString(cipherVal),
                    keyData: keyData,
                    ivData: ivData,
                    transformation: "DESede/\(m)/\(p)",
                    decrypt: true
                )
            }
            let getThemeModeFn: @convention(block) () -> String = { "6" }
            let startBrowserFn: @convention(block) (String, JSValue?, JSValue?) -> Void = { url, titleVal, htmlVal in
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                let title = LegadoJSSandbox.jsValueToString(titleVal)
                let resolvedTitle = title.isEmpty ? "内置浏览器" : title
                let explicitHTML = LegadoJSSandbox.jsValueToString(htmlVal)
                if !explicitHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let effectiveURL = (url.isEmpty || url.lowercased() == "about:blank") ? config.baseUrl : url
                    Task { @MainActor in
                        guard (try? execution.check()) != nil else { return }
                        LegadoUIBridge.shared.openBrowser(url: effectiveURL, title: resolvedTitle, htmlContent: explicitHTML, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                } else if let html = LegadoJSSandbox.decodeDataHTMLURL(url) {
                    Task { @MainActor in
                        guard (try? execution.check()) != nil else { return }
                        LegadoUIBridge.shared.openBrowser(url: config.baseUrl, title: resolvedTitle, htmlContent: html, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                } else {
                    Task { @MainActor in
                        guard (try? execution.check()) != nil else { return }
                        LegadoUIBridge.shared.openBrowser(url: url, title: resolvedTitle, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                }
            }
            let showBrowserFn: @convention(block) (String, JSValue?, JSValue?, JSValue?) -> Void = { urlOrHTML, secondArg, _, _ in
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                let second = LegadoJSSandbox.jsValueToString(secondArg)
                let trimmed = urlOrHTML.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = trimmed.lowercased()
                let isURL = lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:")
                let secondTrimmed = second.trimmingCharacters(in: .whitespacesAndNewlines)
                let secondLooksLikeHTML = isURL && secondTrimmed.contains("<") && secondTrimmed.contains(">")
                Task { @MainActor in
                    guard (try? execution.check()) != nil else { return }
                    if secondLooksLikeHTML {
                        LegadoUIBridge.shared.openBrowser(url: trimmed, title: "详情", htmlContent: secondTrimmed, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    } else if isURL {
                        LegadoUIBridge.shared.openBrowser(url: trimmed, title: secondTrimmed.isEmpty ? "内置浏览器" : secondTrimmed, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    } else {
                        LegadoUIBridge.shared.openBrowser(url: config.baseUrl, title: secondTrimmed.isEmpty ? "网页内容" : secondTrimmed, htmlContent: trimmed, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                }
            }
            let startBrowserAwaitFn: @convention(block) (String, JSValue?, JSValue?) -> [String: Any] = { url, titleVal, _ in
                let title = LegadoJSSandbox.jsValueToString(titleVal)
                if Thread.isMainThread {
                    let emptyFn: @convention(block) () -> String = { "" }
                    return ["body": emptyFn, "url": { url } as @convention(block) () -> String]
                }
                let decodedHTML = LegadoJSSandbox.decodeDataHTMLURL(url)
                let effectiveURL = decodedHTML != nil ? "" : url
                let box = LegadoBrowserWait(url: url)
                let execution = LegadoExecutor.current ?? LegadoExecution(timeout: 180)
                Task { @MainActor in
                    guard !box.isComplete, (try? execution.check()) != nil else { return }
                    LegadoUIBridge.shared.openBrowser(
                        requestID: box.requestID,
                        url: effectiveURL,
                        title: title.isEmpty ? "浏览器验证" : title,
                        htmlContent: decodedHTML,
                        sourceKey: sourceKey,
                        enabledCookieJar: config.source?.enabledCookieJar ?? false,
                        store: config.store
                    ) { res in
                        box.complete(res)
                    }
                }
                do { try execution.wait(box.semaphore, maximum: 180) }
                catch {
                    box.complete(LegadoBrowserResult(url: url, body: ""))
                    Task { @MainActor in LegadoUIBridge.shared.cancelBrowserRequest(box.requestID) }
                }
                let result = box.value
                let bodyFn: @convention(block) () -> String = { result.body }
                let urlFn: @convention(block) () -> String = { result.url }
                return ["body": bodyFn, "url": urlFn]
            }
            let getVerificationCodeFn: @convention(block) (String) -> String = { imageUrl in
                let trimmed = imageUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !Thread.isMainThread else { return "" }
                let box = LegadoVerificationWait()
                let execution = LegadoExecutor.current ?? LegadoExecution(timeout: 180)
                let srcName = config.source?.bookSourceName ?? ""
                let cookieJar = config.source?.enabledCookieJar ?? false
                Task { @MainActor in
                    guard !box.isComplete, (try? execution.check()) != nil else { return }
                    LegadoUIBridge.shared.requestVerificationCode(
                        requestID: box.requestID,
                        imageURL: trimmed,
                        sourceName: srcName,
                        sourceKey: sourceKey,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: sourceHeader,
                        enabledCookieJar: cookieJar,
                        store: config.store
                    ) { code in
                        box.complete(code)
                    }
                }
                do { try execution.wait(box.semaphore, maximum: 180) }
                catch {
                    box.complete("")
                    Task { @MainActor in LegadoUIBridge.shared.cancelVerificationRequest(box.requestID) }
                }
                return box.value
            }
            let noopFn: @convention(block) () -> Void = {}
            let suppressRefreshBridge = config.suppressExploreRefreshBridge
            let refreshExploreFn: @convention(block) () -> Void = {
                guard !suppressRefreshBridge else { return }
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                Task { @MainActor in
                    guard (try? execution.check()) != nil else { return }
                    LegadoUIBridge.shared.refreshExplore(sourceKey: sourceKey)
                }
            }
            let reLoginViewFn: @convention(block) () -> Void = {
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                Task { @MainActor in
                    guard (try? execution.check()) != nil else { return }
                    LegadoUIBridge.shared.reLoginView(sourceKey: sourceKey)
                }
            }
            let searchBookFn: @convention(block) (JSValue?) -> Void = { keywordVal in
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                let kw = LegadoJSSandbox.jsValueToString(keywordVal)
                Task { @MainActor in
                    guard (try? execution.check()) != nil else { return }
                    LegadoUIBridge.shared.openSearch(keyword: kw)
                }
            }
            let openFn: @convention(block) (JSValue?, JSValue?, JSValue?) -> Void = { typeVal, urlVal, _ in
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                let rawType = LegadoJSSandbox.jsValueToString(typeVal).trimmingCharacters(in: .whitespacesAndNewlines)
                let rawURL = LegadoJSSandbox.jsValueToString(urlVal).trimmingCharacters(in: .whitespacesAndNewlines)
                let lowerType = rawType.lowercased()
                Task { @MainActor in
                    guard (try? execution.check()) != nil else { return }
                    if lowerType == "login" {
                        LegadoUIBridge.shared.openLogin(sourceKey: sourceKey)
                    } else if rawURL.lowercased().hasPrefix("http://") || rawURL.lowercased().hasPrefix("https://") {
                        LegadoUIBridge.shared.openBrowser(url: rawURL, title: rawType.isEmpty ? "内置浏览器" : rawType, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    } else if lowerType.hasPrefix("http://") || lowerType.hasPrefix("https://") {
                        LegadoUIBridge.shared.openBrowser(url: rawType, title: "内置浏览器", sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                }
            }

            // Legado AnalyzeRule bridge methods on `java` (`setContent`, `getString`, `getStringList`, `getElements`)
            let makeRuleEngine: @Sendable (String) -> LegadoRuleEngine = { baseUrl in
                let effectiveConfig = LegadoJSContextConfig(
                    source: config.source,
                    baseUrl: baseUrl.isEmpty ? config.baseUrl : baseUrl,
                    keyword: config.keyword,
                    page: config.page,
                    book: config.book,
                    speakText: config.speakText,
                    speakSpeed: config.speakSpeed,
                    resolvedHeaderJSON: sourceHeader,
                    varBag: config.varBag,
                    store: config.store,
                    session: config.session
                )
                return LegadoRuleEngine(config: effectiveConfig)
            }

            let resolveRuleInput: (JSValue?, JSValue?) -> (content: String, isURL: Bool) = { [weak self, weak context] arg2, arg3 in
                var explicitContent: String?
                var isURL = false
                if let arg2, !arg2.isUndefined, !arg2.isNull {
                    if arg2.isBoolean {
                        isURL = arg2.toBool()
                    } else {
                        explicitContent = LegadoJSSandbox.jsValueToString(arg2)
                    }
                }
                if let arg3, !arg3.isUndefined, !arg3.isNull, arg3.isBoolean {
                    isURL = arg3.toBool()
                }
                let content: String = {
                    if let explicitContent { return explicitContent }
                    if let current = self?.activeContent, !current.isEmpty { return current }
                    if let srcVal = context?.objectForKeyedSubscript("src"), !srcVal.isUndefined, !srcVal.isNull {
                        let s = LegadoJSSandbox.jsValueToString(srcVal)
                        if !s.isEmpty { return s }
                    }
                    if let resVal = context?.objectForKeyedSubscript("result"), !resVal.isUndefined, !resVal.isNull {
                        return LegadoJSSandbox.jsValueToString(resVal)
                    }
                    return ""
                }()
                return (content, isURL)
            }

            let setContentFn: @convention(block) (JSValue?, JSValue?) -> JSValue? = { [weak self, weak context] contentVal, baseUrlVal in
                self?.activeContent = LegadoJSSandbox.jsValueToString(contentVal)
                if let baseUrlVal, !baseUrlVal.isUndefined, !baseUrlVal.isNull {
                    let b = LegadoJSSandbox.jsValueToString(baseUrlVal).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !b.isEmpty {
                        self?.activeBaseUrl = b
                    }
                }
                return context?.objectForKeyedSubscript("java")
            }

            let getStringFn: @convention(block) (JSValue?, JSValue?, JSValue?) -> String = { [weak self] ruleVal, arg2, arg3 in
                let rule = LegadoJSSandbox.jsValueToString(ruleVal)
                guard !rule.isEmpty else { return "" }
                let (content, isURL) = resolveRuleInput(arg2, arg3)
                let engine = makeRuleEngine(self?.activeBaseUrl ?? config.baseUrl)
                return (try? engine.evaluateString(rule: rule, in: content, isURL: isURL)) ?? ""
            }

            let getStringListFn: @convention(block) (JSValue?, JSValue?, JSValue?) -> [String] = { [weak self] ruleVal, arg2, arg3 in
                let rule = LegadoJSSandbox.jsValueToString(ruleVal)
                guard !rule.isEmpty else { return [] }
                let (content, isURL) = resolveRuleInput(arg2, arg3)
                let engine = makeRuleEngine(self?.activeBaseUrl ?? config.baseUrl)
                let raw = (try? engine.evaluateList(rule: rule, in: content)) ?? []
                if isURL {
                    return raw.map { engine.resolveURL($0) }
                }
                return raw
            }

            let getString0Fn: @convention(block) (JSValue?, JSValue?, JSValue?) -> String = { [weak self] ruleVal, arg2, arg3 in
                let rule = LegadoJSSandbox.jsValueToString(ruleVal)
                guard !rule.isEmpty else { return "" }
                let (content, isURL) = resolveRuleInput(arg2, arg3)
                let engine = makeRuleEngine(self?.activeBaseUrl ?? config.baseUrl)
                if let list = try? engine.evaluateList(rule: rule, in: content), let first = list.first {
                    return isURL ? engine.resolveURL(first) : first
                }
                return (try? engine.evaluateString(rule: rule, in: content, isURL: isURL)) ?? ""
            }

            let getElementsFn: @convention(block) (JSValue?) -> [String] = { [weak self] ruleVal in
                let rule = LegadoJSSandbox.jsValueToString(ruleVal)
                guard !rule.isEmpty else { return [] }
                let (content, _) = resolveRuleInput(nil, nil)
                let engine = makeRuleEngine(self?.activeBaseUrl ?? config.baseUrl)
                return (try? engine.evaluateList(rule: rule, in: content)) ?? []
            }

            let queryTTFFn: @convention(block) (JSValue?) -> [String: Any] = { fontArg in
                let ttf: LegadoQueryTTF? = {
                    guard let fontArg, !fontArg.isUndefined, !fontArg.isNull else { return nil }
                    if let nums = fontArg.toObject() as? [NSNumber], !nums.isEmpty {
                        let bytes = nums.map { UInt8(truncatingIfNeeded: $0.intValue) }
                        return LegadoQueryTTF(data: Data(bytes))
                    }
                    let str = LegadoJSSandbox.jsValueToString(fontArg)
                    return LegadoQueryTTF(base64: str)
                }()
                let getGlyfByUnicodeFn: @convention(block) (Int) -> String = { unicode in
                    ttf?.getGlyf(byUnicode: unicode) ?? ""
                }
                let getUnicodeByGlyfFn: @convention(block) (String) -> Int = { glyf in
                    ttf?.getUnicode(byGlyf: glyf) ?? 0
                }
                let getGlyfByCharFn: @convention(block) (String) -> String = { chStr in
                    guard let ch = chStr.first else { return "" }
                    return ttf?.getGlyf(for: ch) ?? ""
                }
                let getCharByGlyfFn: @convention(block) (String) -> String = { glyf in
                    guard let ch = ttf?.getCharacter(byGlyf: glyf) else { return "" }
                    return String(ch)
                }
                return [
                    "isValid": ttf != nil,
                    "glyphCount": ttf?.glyphCount ?? 0,
                    "getGlyfByUnicode": getGlyfByUnicodeFn,
                    "getUnicodeByGlyf": getUnicodeByGlyfFn,
                    "getGlyfByChar": getGlyfByCharFn,
                    "getCharByGlyf": getCharByGlyfFn
                ]
            }

            let javaObj: [String: Any] = [
                "setContent": setContentFn,
                "getString": getStringFn,
                "getString0": getString0Fn,
                "getStringList": getStringListFn,
                "getElements": getElementsFn,
                "ajax": ajaxFn,
                "connect": connectFn,
                "head": headFn,
                "post": postFn,
                "put": putFn,
                "get": getFn,
                "log": logFn,
                "toast": toastFn,
                "longToast": longToastFn,
                "base64Encode": base64EncodeFn,
                "base64Decode": base64DecodeFn,
                "base64DecodeToByteArray": base64DecodeToBytesFn,
                "hexDecodeToString": hexDecodeFn,
                "hexEncodeToString": hexEncodeFn,
                "md5Encode": md5Fn,
                "md5Encode16": md516Fn,
                "encodeURI": encodeURIFn,
                "strToBytes": strToBytesFn,
                "timeFormat": timeFormatFn,
                "s2t": s2tFn,
                "t2s": t2sFn,
                "deviceID": deviceIDFn,
                "androidId": deviceIDFn,
                "getWebViewUA": getWebViewUAFn,
                "getCookie": javaGetCookieFn,
                "createSymmetricCrypto": symmetricCryptoFn,
                "aesBase64DecodeToString": aesBase64DecodeToStringFn,
                "aesBase64DecodeToByteArray": aesBase64DecodeToByteArrayFn,
                "aesDecodeToString": aesDecodeToStringFn,
                "aesEncodeToBase64String": aesEncodeToBase64StringFn,
                "tripleDESEncodeBase64Str": tripleDESEncodeFn,
                "tripleDESDecodeStr": tripleDESDecodeFn,
                "getThemeMode": getThemeModeFn,
                "startBrowser": startBrowserFn,
                "startBrowserDp": startBrowserFn,
                "showReadingBrowser": startBrowserFn,
                "showBrowser": showBrowserFn,
                "startBrowserAwait": startBrowserAwaitFn,
                "getVerificationCode": getVerificationCodeFn,
                "queryTTF": queryTTFFn,
                "refreshExplore": refreshExploreFn,
                "refreshBookInfo": noopFn,
                "reLoginView": reLoginViewFn,
                "refreshContent": noopFn,
                "searchBook": searchBookFn,
                "open": openFn
            ]
            context.setObject(javaObj, forKeyedSubscript: "java" as NSString)

            // 3. Bind `source` bridge
            let getSourceVarFn: @convention(block) () -> String = {
                config.store.getSourceVariable(sourceKey: sourceKey)
            }
            let setSourceVarFn: @convention(block) (JSValue?) -> String = { val in
                let str = LegadoJSSandbox.jsValueToString(val)
                config.store.setSourceVariable(str, sourceKey: sourceKey)
                return str
            }
            let sourceGetKeyValFn: @convention(block) (String) -> String = { key in
                config.store.getSourceVariableKey(key, sourceKey: sourceKey)
            }
            let sourcePutKeyValFn: @convention(block) (String, JSValue?) -> String = { key, val in
                let str = LegadoJSSandbox.jsValueToString(val)
                config.store.putSourceVariableKey(key, value: str, sourceKey: sourceKey)
                return str
            }
            let getLoginInfoFn: @convention(block) () -> String = { [weak context] in
                let info = config.store.getLoginInfoJSON(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return info.isEmpty ? "{}" : info
            }
            let getLoginInfoMapFn: @convention(block) () -> [String: String] = { [weak context] in
                let map = config.store.getLoginInfoMap(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return map
            }
            let putLoginInfoFn: @convention(block) (JSValue?) -> Bool = { val in
                let str = LegadoJSSandbox.jsValueToString(val)
                return config.store.putLoginInfo(str, sourceKey: sourceKey).isSuccess
            }
            let removeLoginInfoFn: @convention(block) () -> Void = {
                config.store.removeLoginInfo(sourceKey: sourceKey)
            }
            let getLoginHeaderFn: @convention(block) () -> String = { [weak context] in
                let header = config.store.getLoginHeader(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return header
            }
            let getLoginHeaderMapFn: @convention(block) () -> [String: String] = { [weak context] in
                let map = config.store.getLoginHeaderMap(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return map
            }
            let putLoginHeaderFn: @convention(block) (JSValue?) -> Void = { val in
                config.store.putLoginHeader(LegadoJSSandbox.jsValueToString(val), sourceKey: sourceKey)
            }
            let removeLoginHeaderFn: @convention(block) () -> Void = {
                config.store.removeLoginHeader(sourceKey: sourceKey)
            }
            let getSourceKeyFn: @convention(block) () -> String = { sourceKey }

            let savedLoginMap = config.store.getLoginInfoMap(sourceKey: sourceKey)
            if let error = config.store.credentialState(sourceKey: sourceKey).readFailure { throw error }
            let sourceObj: [String: Any] = [
                "getVariable": getSourceVarFn,
                "setVariable": setSourceVarFn,
                "putVariable": setSourceVarFn,
                "get": sourceGetKeyValFn,
                "put": sourcePutKeyValFn,
                "refreshExplore": refreshExploreFn,
                "getLoginInfo": getLoginInfoFn,
                "getLoginInfoMap": getLoginInfoMapFn,
                "loginInfoMap": savedLoginMap,
                "putLoginInfo": putLoginInfoFn,
                "removeLoginInfo": removeLoginInfoFn,
                "getLoginHeader": getLoginHeaderFn,
                "getLoginHeaderMap": getLoginHeaderMapFn,
                "putLoginHeader": putLoginHeaderFn,
                "removeLoginHeader": removeLoginHeaderFn,
                "getKey": getSourceKeyFn,
                "loginUrl": config.source?.loginUrl ?? "",
                "bookSourceUrl": sourceKey,
                "bookSourceName": config.source?.bookSourceName ?? "",
                "bookSourceGroup": config.source?.bookSourceGroup ?? ""
            ]
            context.setObject(sourceObj, forKeyedSubscript: "source" as NSString)

            // 4. Bind `cookie` bridge (explicit JS cookie.* always works per-source; enabledCookieJar only gates automatic HTTP jar traffic)
            let cookieGetFn: @convention(block) (String) -> String = { url in
                config.store.getCookie(for: url, sourceKey: sourceKey)
            }
            let cookieSetFn: @convention(block) (String, String) -> Void = { url, c in
                config.store.setCookie(c, for: url, sourceKey: sourceKey)
            }
            let cookieReplaceFn: @convention(block) (String, String) -> Void = { url, c in
                config.store.replaceCookie(c, for: url, sourceKey: sourceKey)
            }
            let cookieRemoveFn: @convention(block) (String) -> Void = { url in
                config.store.removeCookie(for: url, sourceKey: sourceKey)
            }
            let cookieGetKeyFn: @convention(block) (String, String) -> String = { url, key in
                config.store.getCookieValue(for: url, key: key, sourceKey: sourceKey)
            }
            let cookieObj: [String: Any] = [
                "getCookie": cookieGetFn,
                "setCookie": cookieSetFn,
                "replaceCookie": cookieReplaceFn,
                "removeCookie": cookieRemoveFn,
                "getKey": cookieGetKeyFn
            ]
            context.setObject(cookieObj, forKeyedSubscript: "cookie" as NSString)

            // 5. Bind `cache` bridge
            let cachePutMemFn: @convention(block) (String, JSValue?) -> Void = { k, v in
                config.store.putMemory(key: "\(sourceKey)::\(k)", value: LegadoJSSandbox.jsValueToString(v))
            }
            let cacheGetMemFn: @convention(block) (String) -> Any = { k in
                config.store.getFromMemoryOptional(key: "\(sourceKey)::\(k)") ?? NSNull()
            }
            let cacheDelMemFn: @convention(block) (String) -> Void = { k in
                config.store.deleteMemory(key: "\(sourceKey)::\(k)")
            }
            let cachePutFn: @convention(block) (String, JSValue?, JSValue?) -> Void = { k, v, t in
                let ttl = Int(LegadoJSSandbox.jsValueToString(t)) ?? 0
                config.store.putDiskCache(key: "\(sourceKey)::\(k)", value: LegadoJSSandbox.jsValueToString(v), ttlSeconds: ttl)
            }
            let cacheGetFn: @convention(block) (String) -> Any = { k in
                config.store.getDiskCacheOptional(key: "\(sourceKey)::\(k)") ?? NSNull()
            }
            let cacheDelFn: @convention(block) (String) -> Void = { k in
                config.store.deleteDiskCache(key: "\(sourceKey)::\(k)")
            }
            let cacheObj: [String: Any] = [
                "putMemory": cachePutMemFn,
                "getFromMemory": cacheGetMemFn,
                "deleteMemory": cacheDelMemFn,
                "put": cachePutFn,
                "get": cacheGetFn,
                "delete": cacheDelFn
            ]
            context.setObject(cacheObj, forKeyedSubscript: "cache" as NSString)

            // 6. Bind `book` & `chapter`
            let getBookVarFn: @convention(block) (JSValue?) -> String = { keyVal in
                let k = LegadoJSSandbox.jsValueToString(keyVal)
                return config.store.getBookVariable(bookKey: bookKey, key: k.isEmpty ? nil : k)
            }
            let putBookVarFn: @convention(block) (String, JSValue?) -> String = { k, v in
                let str = LegadoJSSandbox.jsValueToString(v)
                config.store.setBookVariable(str, bookKey: bookKey, key: k)
                return str
            }
            let setUseReplaceFn: @convention(block) (Bool) -> Void = { _ in }
            let bookSnapshot = config.book ?? LegadoJSBookSnapshot()
            let bookObj: [String: Any] = [
                "name": bookSnapshot.name,
                "author": bookSnapshot.author,
                "intro": bookSnapshot.intro,
                "bookUrl": bookSnapshot.bookUrl,
                "tocUrl": bookSnapshot.tocUrl,
                "type": bookSnapshot.type,
                "durChapterIndex": bookSnapshot.durChapterIndex,
                "durChapterTitle": bookSnapshot.durChapterTitle,
                "order": 0,
                "imageStyle": "TEXT",
                "variable": config.store.getBookVariable(bookKey: bookKey),
                "getVariable": getBookVarFn,
                "putVariable": putBookVarFn,
                "setUseReplaceRule": setUseReplaceFn,
                "readConfig": ["useReplaceRule": true]
            ]
            context.setObject(bookObj, forKeyedSubscript: "book" as NSString)
            context.setObject([
                "index": config.chapterIndex,
                "title": config.chapterTitle,
                "url": config.chapterUrl
            ] as [String: Any], forKeyedSubscript: "chapter" as NSString)

            // 7. Inject Rhino / Android `Packages` compatibility shim (including native AES-GCM & UTF-8 bytes)
            let sleepFn: @convention(block) (Double) -> Void = { ms in
                guard ms.isFinite else { return }
                let bounded = min(max(0, ms), 5000) / 1000.0
                if let execution = LegadoExecutor.current {
                    let end = ProcessInfo.processInfo.systemUptime + bounded
                    while ProcessInfo.processInfo.systemUptime < end {
                        guard (try? execution.check()) != nil else { return }
                        Thread.sleep(forTimeInterval: min(0.025, max(0, end - ProcessInfo.processInfo.systemUptime)))
                    }
                } else {
                    Thread.sleep(forTimeInterval: bounded)
                }
            }
            let strToUtf8BytesFn: @convention(block) (String) -> [Int] = { s in
                Data(s.utf8).map { Int($0) }
            }
            let strToCharsetBytesFn: @convention(block) (String, String) -> [Int] = { s, cs in
                LegadoJSSandbox.encodeStringBytes(s, charset: cs)
            }
            let jsoupStoreRef = self.jsoupStore
            let jsoupParseFn: @convention(block) (String, String) -> Int = { html, baseUri in
                let doc = (try? SwiftSoup.parse(html, baseUri.isEmpty ? config.baseUrl : baseUri)) ?? Document("")
                return jsoupStoreRef.store(doc)
            }
            let jsoupSelectFn: @convention(block) (Int, String) -> [Int] = { handleID, css in
                guard let el = jsoupStoreRef.element(for: handleID),
                      !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let matched = try? el.select(css) else { return [] }
                return matched.array().map { jsoupStoreRef.store($0) }
            }
            let jsoupTextFn: @convention(block) (Int) -> String = { handleID in
                guard let el = jsoupStoreRef.element(for: handleID) else { return "" }
                return (try? el.text()) ?? ""
            }
            let jsoupHtmlFn: @convention(block) (Int) -> String = { handleID in
                guard let el = jsoupStoreRef.element(for: handleID) else { return "" }
                return (try? el.html()) ?? ""
            }
            let jsoupOuterHtmlFn: @convention(block) (Int) -> String = { handleID in
                guard let el = jsoupStoreRef.element(for: handleID) else { return "" }
                return (try? el.outerHtml()) ?? ""
            }
            let jsoupTagNameFn: @convention(block) (Int) -> String = { handleID in
                guard let el = jsoupStoreRef.element(for: handleID) else { return "" }
                return el.tagName()
            }
            let jsoupAttrGetFn: @convention(block) (Int, String) -> String = { handleID, key in
                guard let el = jsoupStoreRef.element(for: handleID) else { return "" }
                return (try? el.attr(key)) ?? ""
            }
            let jsoupAttrSetFn: @convention(block) (Int, String, String) -> Void = { handleID, key, val in
                guard let el = jsoupStoreRef.element(for: handleID) else { return }
                _ = try? el.attr(key, val)
            }
            let utf8BytesToStrFn: @convention(block) (JSValue?) -> String = { val in
                guard let bytes = LegadoJSSandbox.jsBytesToData(val) else {
                    return LegadoJSSandbox.jsValueToString(val)
                }
                return String(data: bytes, encoding: .utf8) ?? ""
            }
            let aesGcmSealFn: @convention(block) (JSValue?, JSValue?, JSValue?, Int) -> Any = { keyVal, ivVal, plainVal, tagBits in
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                let plainData = LegadoJSSandbox.jsBytesToData(plainVal) ?? Data(LegadoJSSandbox.jsValueToString(plainVal).utf8)
                guard let sealed = LegadoJSSandbox.aesGcmEncryptBytes(
                    key: keyData,
                    iv: ivData,
                    plaintext: plainData,
                    tagBitLength: tagBits
                ) else {
                    return NSNull()
                }
                return sealed.map { Int($0) }
            }
            let aesGcmOpenFn: @convention(block) (JSValue?, JSValue?, JSValue?, Int) -> Any = { keyVal, ivVal, combinedVal, tagBits in
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                guard let combinedData = LegadoJSSandbox.jsBytesToData(combinedVal)
                        ?? Data(base64Encoded: LegadoJSSandbox.jsValueToString(combinedVal).trimmingCharacters(in: .whitespacesAndNewlines), options: .ignoreUnknownCharacters),
                      let decrypted = LegadoJSSandbox.aesGcmDecryptBytesOptional(
                          key: keyData,
                          iv: ivData,
                          combinedCipherAndTag: combinedData,
                          tagBitLength: tagBits
                      ) else {
                    return NSNull()
                }
                return decrypted.map { Int($0) }
            }
            let symmetricCryptBytesFn: @convention(block) (JSValue?, JSValue?, JSValue?, String, Bool) -> Any = { inVal, keyVal, ivVal, transformation, decrypt in
                let inData = LegadoJSSandbox.jsBytesToData(inVal) ?? Data(LegadoJSSandbox.jsValueToString(inVal).utf8)
                let keyData = LegadoJSSandbox.jsKeyOrIVToData(keyVal)
                let ivData = LegadoJSSandbox.jsKeyOrIVToData(ivVal)
                guard let out = LegadoJSSandbox.symmetricCryptRawBytes(
                    inData,
                    keyData: keyData,
                    ivData: ivData,
                    transformation: transformation,
                    decrypt: decrypt
                ) else {
                    return NSNull()
                }
                return out.map { Int($0) }
            }
            let directHTTPFn: @convention(block) (String, String, JSValue?, Double, Bool) -> [String: Any] = { method, urlStr, headersVal, timeoutMs, followRedirects in
                var optDict: [String: Any] = ["method": method.isEmpty ? "GET" : method.uppercased()]
                if let hObj = headersVal?.toObject() as? [String: Any], !hObj.isEmpty {
                    optDict["headers"] = hObj
                }
                let optJSON = (try? JSONSerialization.data(withJSONObject: optDict))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let timeoutSec = timeoutMs.isFinite && timeoutMs > 0 ? max(1.0, min(timeoutMs / 1000.0, 30.0)) : 15.0
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: "\(urlStr),\(optJSON)",
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: nil,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: false,
                        concurrentRate: nil,
                        followRedirects: followRedirects,
                        includeLoginHeader: false,
                        timeoutOverride: timeoutSec
                    )
                    let contentType = resp.headers["content-type"] ?? ""
                    let contentLength = Int(resp.headers["content-length"] ?? "") ?? -1
                    return [
                        "statusCode": resp.statusCode,
                        "body": resp.body,
                        "contentType": contentType,
                        "contentLength": contentLength,
                        "headers": resp.headers
                    ]
                } catch {
                    return ["statusCode": 0, "body": "", "contentType": "", "contentLength": -1, "headers": [:] as [String: String]]
                }
            }
            let topPrivateDomainFn: @convention(block) (String) -> String = { urlString in
                LegadoJSSandbox.topPrivateDomain(for: urlString)
            }
            context.setObject(sleepFn, forKeyedSubscript: "__legadoSleep" as NSString)
            context.setObject(strToUtf8BytesFn, forKeyedSubscript: "__legadoStrToUtf8" as NSString)
            context.setObject(strToCharsetBytesFn, forKeyedSubscript: "__legadoStrToBytes" as NSString)
            context.setObject(utf8BytesToStrFn, forKeyedSubscript: "__legadoUtf8ToStr" as NSString)
            context.setObject(aesGcmSealFn, forKeyedSubscript: "__legadoAesGcmSeal" as NSString)
            context.setObject(aesGcmOpenFn, forKeyedSubscript: "__legadoAesGcmOpen" as NSString)
            context.setObject(symmetricCryptBytesFn, forKeyedSubscript: "__legadoSymmetricCryptBytes" as NSString)
            context.setObject(directHTTPFn, forKeyedSubscript: "__legadoDirectHTTP" as NSString)
            context.setObject(topPrivateDomainFn, forKeyedSubscript: "__legadoTopPrivateDomain" as NSString)
            context.setObject(jsoupParseFn, forKeyedSubscript: "__legadoJsoupParse" as NSString)
            context.setObject(jsoupSelectFn, forKeyedSubscript: "__legadoJsoupSelect" as NSString)
            context.setObject(jsoupTextFn, forKeyedSubscript: "__legadoJsoupText" as NSString)
            context.setObject(jsoupHtmlFn, forKeyedSubscript: "__legadoJsoupHtml" as NSString)
            context.setObject(jsoupOuterHtmlFn, forKeyedSubscript: "__legadoJsoupOuterHtml" as NSString)
            context.setObject(jsoupTagNameFn, forKeyedSubscript: "__legadoJsoupTagName" as NSString)
            context.setObject(jsoupAttrGetFn, forKeyedSubscript: "__legadoJsoupAttrGet" as NSString)
            context.setObject(jsoupAttrSetFn, forKeyedSubscript: "__legadoJsoupAttrSet" as NSString)
            context.evaluateScript(LegadoJSSandbox.rhinoCompatibilityShim)

            // 8. Inject `jsLib` ONCE
            if let jsLib = config.source?.jsLib, !jsLib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                jsExceptionMessage = nil
                context.evaluateScript(jsLib)
                if let libErr = jsExceptionMessage {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[jsLib warning] \(libErr)") }
                    jsExceptionMessage = nil
                }
            }

            // 9. Inject optional prelude (e.g. `loginUrl` functions) ONCE
            if let extraPrelude, !extraPrelude.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                jsExceptionMessage = nil
                context.evaluateScript(extraPrelude)
                if let preludeErr = jsExceptionMessage {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[loginUrl warning] \(preludeErr)") }
                    jsExceptionMessage = nil
                }
            }
        }

        func setChapterIndex(_ index: Int) {
            context.setObject(["index": index], forKeyedSubscript: "chapter" as NSString)
        }

        func evaluate(script: String, result: String, rawContent: String? = nil, parseResultAsJSON: Bool = false) throws -> String {
            activeBaseUrl = initialBaseUrl
            let sourceContent = rawContent ?? result
            activeContent = sourceContent
            context.setObject(sourceContent, forKeyedSubscript: "src" as NSString)
            if parseResultAsJSON,
               let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines) as String?,
               (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
               let jsonData = trimmed.data(using: .utf8),
               let jsonObject = try? JSONSerialization.jsonObject(with: jsonData) {
                context.setObject(jsonObject, forKeyedSubscript: "result" as NSString)
                context.evaluateScript("__legadoAttachMapGet(result);")
            } else {
                context.setObject(result, forKeyedSubscript: "result" as NSString)
            }
            return try runScriptBody(script)
        }

        func evaluate(script: String, jsonObject: Any) throws -> String {
            activeBaseUrl = initialBaseUrl
            if JSONSerialization.isValidJSONObject(jsonObject),
               let data = try? JSONSerialization.data(withJSONObject: jsonObject),
               let jsonString = String(data: data, encoding: .utf8) {
                activeContent = jsonString
            } else {
                activeContent = ""
            }
            context.setObject(jsonObject, forKeyedSubscript: "result" as NSString)
            context.setObject(jsonObject, forKeyedSubscript: "src" as NSString)
            context.evaluateScript("__legadoAttachMapGet(result);")
            return try runScriptBody(script)
        }

        private func runScriptBody(_ script: String) throws -> String {
            var trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#!") {
                if let newline = trimmed.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
                    trimmed = String(trimmed[newline...]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    return ""
                }
            }
            guard !trimmed.isEmpty else { return "" }

            jsExceptionMessage = nil
            let prevResult = context.objectForKeyedSubscript("result")
            // Wrap in an ES block `{ ... }` so `let`/`const` stay block-scoped across repeated
            // evaluations in a reused `JSContext` while preserving the exact completion value
            // and executing the script strictly ONCE (never double-executing side-effecting scripts!).
            let wrapped = "{\n\(trimmed)\n}"
            var value = context.evaluateScript(wrapped)

            // Parse-time SyntaxError (0 statements executed):
            // - bare object literal `<js>{"Authorization":"Bearer ..."}</js>` -> `{ {"Authorization":...} }` fails with `Unexpected token ':'`
            // - top-level `return ...` -> wrap in IIFE
            if let err = jsExceptionMessage, err.lowercased().contains("syntaxerror") {
                if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
                    jsExceptionMessage = nil
                    value = context.evaluateScript("(\(trimmed))")
                }
                if let err2 = jsExceptionMessage,
                   err2.lowercased().contains("syntaxerror") && err2.lowercased().contains("return") {
                    jsExceptionMessage = nil
                    value = context.evaluateScript("(function(){\n\(trimmed)\n})()")
                }
            }

            if let err = jsExceptionMessage {
                throw BookProviderError.parseError("JS 规则错误：\(err)")
            }

            // Legado/Rhino semantics: when a script's final statement produces `undefined`
            // (e.g. `result = cleanText(content); if (t2sOn) { result = java.s2t(result); }`),
            // fall back to `result` if the script mutated it—never leaking an untouched input object.
            if value == nil || value!.isUndefined {
                if let currResult = context.objectForKeyedSubscript("result"),
                   !currResult.isUndefined,
                   !currResult.isNull {
                    let unchanged = prevResult.map { currResult.isEqual(to: $0) } ?? false
                    if !unchanged {
                        return LegadoJSSandbox.jsValueToString(currResult)
                    }
                }
            }

            return LegadoJSSandbox.jsValueToString(value)
        }
    }
}
