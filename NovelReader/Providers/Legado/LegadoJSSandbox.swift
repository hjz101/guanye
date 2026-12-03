import CryptoKit
import Foundation
import JavaScriptCore

/// Sandboxed JavaScriptCore evaluator for Legado 3.0 `@js:` and `<js>...</js>` snippets.
/// Runs with isolated fresh context, zero local filesystem access, and safe helper bridge.
enum LegadoJSSandbox {
    static func evaluate(
        script: String,
        result: String,
        baseUrl: String,
        keyword: String = "",
        variables: [String: String] = [:]
    ) throws -> String {
        guard let context = JSContext() else {
            throw BookProviderError.parseError("无法创建 JavaScriptCore 执行环境")
        }

        var jsExceptionMessage: String?
        context.exceptionHandler = { _, exception in
            jsExceptionMessage = exception?.toString() ?? "JS 执行异常"
        }

        var localVars = variables

        // Bind Legado standard globals
        context.setObject(result, forKeyedSubscript: "result" as NSString)
        context.setObject(baseUrl, forKeyedSubscript: "baseUrl" as NSString)
        context.setObject(keyword, forKeyedSubscript: "key" as NSString)

        // Minimal safe `java` bridge (no local file access, no privileged system APIs)
        let putFn: @convention(block) (String, String) -> String = { k, v in
            localVars[k] = v
            return v
        }
        let getFn: @convention(block) (String) -> String = { k in
            localVars[k] ?? ""
        }
        let base64EncodeFn: @convention(block) (String) -> String = { text in
            Data(text.utf8).base64EncodedString()
        }
        let base64DecodeFn: @convention(block) (String) -> String = { b64 in
            guard let data = Data(base64Encoded: b64) else { return "" }
            return String(data: data, encoding: .utf8) ?? ""
        }
        let md5Fn: @convention(block) (String) -> String = { text in
            let digest = Insecure.MD5.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        let encodeURIFn: @convention(block) (String) -> String = { text in
            text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        }

        let javaObj: [String: Any] = [
            "put": putFn,
            "get": getFn,
            "base64Encode": base64EncodeFn,
            "base64Decode": base64DecodeFn,
            "md5Encode": md5Fn,
            "encodeURI": encodeURIFn
        ]
        context.setObject(javaObj, forKeyedSubscript: "java" as NSString)

        // Wrap script in an IIFE if it contains explicit return, otherwise evaluate directly
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: JSValue?
        if trimmed.contains("return ") {
            value = context.evaluateScript("(function(){\n\(trimmed)\n})()")
        } else {
            value = context.evaluateScript(trimmed)
        }

        if let err = jsExceptionMessage {
            throw BookProviderError.parseError("JS 规则错误：\(err)")
        }

        guard let value, !value.isUndefined, !value.isNull else {
            return ""
        }
        return value.toString() ?? ""
    }
}
