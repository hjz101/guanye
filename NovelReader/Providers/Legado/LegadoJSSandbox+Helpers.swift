import CommonCrypto
import CryptoKit
import Foundation
import JavaScriptCore
import PublicSuffixList

extension LegadoJSSandbox {
    // MARK: - Rhino Compatibility Shim

    static let rhinoCompatibilityShim = """
    function __legadoAttachMapGet(obj) {
      if (obj && typeof obj === 'object' && !Array.isArray(obj) && typeof obj.get !== 'function') {
        try {
          Object.defineProperty(obj, 'get', {
            enumerable: false,
            configurable: true,
            value: function(k) { return Object.prototype.hasOwnProperty.call(obj, k) ? obj[k] : null; }
          });
          Object.defineProperty(obj, 'containsKey', {
            enumerable: false,
            configurable: true,
            value: function(k) { return Object.prototype.hasOwnProperty.call(obj, k); }
          });
        } catch (e) {}
      }
      return obj;
    }
    (function() {
      if (typeof source !== 'undefined') {
        if (typeof source.getLoginInfoMap === 'function') {
          var __origGetLoginInfoMap = source.getLoginInfoMap;
          source.getLoginInfoMap = function() {
            return __legadoAttachMapGet(__origGetLoginInfoMap() || {});
          };
          try {
            Object.defineProperty(source, 'loginInfoMap', {
              configurable: true,
              enumerable: true,
              get: function() { return source.getLoginInfoMap(); }
            });
          } catch (e) {}
        }
        if (typeof source.getLoginHeaderMap === 'function') {
          var __origGetLoginHeaderMap = source.getLoginHeaderMap;
          source.getLoginHeaderMap = function() {
            return __legadoAttachMapGet(__origGetLoginHeaderMap() || {});
          };
          try {
            Object.defineProperty(source, 'loginHeaderMap', {
              configurable: true,
              enumerable: true,
              get: function() { return source.getLoginHeaderMap(); }
            });
          } catch (e) {}
        }
      }
    })();
    var Packages = {
      android: {
        util: {
          Base64: {
            __javaSimpleName: 'Base64',
            DEFAULT: 0,
            NO_PADDING: 1,
            NO_WRAP: 2,
            CRLF: 4,
            URL_SAFE: 8,
            encodeToString: function(input, flags) {
              var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
              var f = Number(flags) || 0;
              if ((f & 8) !== 0) chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
              if (!(Array.isArray(input) || (input && typeof input.length === 'number' && typeof input !== 'string'))) {
                return String(input == null ? '' : input);
              }
              var bytes = [];
              for (var i = 0; i < input.length; i++) bytes.push(((Number(input[i]) % 256) + 256) % 256);
              var out = '';
              for (var j = 0; j < bytes.length; j += 3) {
                var b0 = bytes[j];
                var has1 = (j + 1) < bytes.length;
                var has2 = (j + 2) < bytes.length;
                var b1 = has1 ? bytes[j + 1] : 0;
                var b2 = has2 ? bytes[j + 2] : 0;
                out += chars.charAt(b0 >> 2);
                out += chars.charAt(((b0 & 3) << 4) | (b1 >> 4));
                if (has1) out += chars.charAt(((b1 & 15) << 2) | (b2 >> 6));
                else if ((f & 1) === 0) out += '=';
                if (has2) out += chars.charAt(b2 & 63);
                else if ((f & 1) === 0) out += '=';
              }
              return out;
            },
            decode: function(input, flags) {
              if (Array.isArray(input)) input = __legadoUtf8ToStr(input);
              var s = String(input == null ? '' : input).replace(/\\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
              var map = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
              var bytes = [];
              var buf = 0, bits = 0;
              for (var i = 0; i < s.length; i++) {
                var c = s.charAt(i);
                if (c === '=') break;
                var v = map.indexOf(c);
                if (v < 0) continue;
                buf = (buf << 6) | v;
                bits += 6;
                if (bits >= 8) {
                  bits -= 8;
                  bytes.push((buf >> bits) & 255);
                }
              }
              return bytes;
            }
          }
        }
      },
      java: {
        lang: {
          Thread: {
            __javaSimpleName: 'Thread',
            sleep: function(ms) { __legadoSleep(Number(ms) || 0); }
          },
          System: {
            __javaSimpleName: 'System',
            arraycopy: function(src, srcPos, dest, destPos, length) {
              var n = Number(length) || 0;
              if (n < 0 || n > 16777216) throw new RangeError('System.arraycopy length out of bounds');
              for (var i = 0; i < n; i++) {
                dest[destPos + i] = src[srcPos + i];
              }
            }
          },
          String: function(v, charset) {
            var str = Array.isArray(v) ? __legadoUtf8ToStr(v) : String(v == null ? '' : v);
            if (!(this instanceof Packages.java.lang.String)) return str;
            this._str = str;
            this.getBytes = function(cs) { return __legadoStrToBytes(this._str, cs ? String(cs) : 'UTF-8'); };
            this.toString = function(cs) { return this._str; };
            this.valueOf = function() { return this._str; };
          }
        },
        util: {
          Arrays: {
            __javaSimpleName: 'Arrays',
            copyOf: function(arr, newLen) {
              var n = Number(newLen) || 0;
              if (n < 0 || n > 16777216) throw new RangeError('Arrays.copyOf length out of bounds');
              var out = new Array(n);
              for (var i = 0; i < n; i++) {
                out[i] = (i < arr.length) ? arr[i] : 0;
              }
              return out;
            }
          },
          Base64: {
            __javaSimpleName: 'Base64',
            getDecoder: function() {
              return {
                decode: function(input) {
                  return Packages.android.util.Base64.decode(input, 0);
                }
              };
            },
            getUrlDecoder: function() {
              return {
                decode: function(input) {
                  return Packages.android.util.Base64.decode(input, 8);
                }
              };
            },
            getEncoder: function() {
              return {
                encodeToString: function(bytes) {
                  return Packages.android.util.Base64.encodeToString(bytes, 2);
                }
              };
            }
          }
        },
        io: {
          InputStreamReader: function(stream, charset) {
            this._text = (stream && typeof stream._text === 'string') ? stream._text : String(stream == null ? '' : stream);
            this._charset = charset || 'UTF-8';
          },
          BufferedReader: function(reader) {
            var raw = (reader && typeof reader._text === 'string') ? reader._text : '';
            this._lines = raw.length > 0 ? raw.replace(/\\r\\n/g, '\\n').replace(/\\r/g, '\\n').split('\\n') : [];
            this._idx = 0;
            this.readLine = function() {
              if (this._idx >= this._lines.length) return null;
              return this._lines[this._idx++];
            };
            this.close = function() { this._idx = this._lines.length; };
          }
        },
        net: {
          URL: function(u) {
            if (!(this instanceof Packages.java.net.URL)) return new Packages.java.net.URL(u);
            var s = String(u || '');
            var m = s.match(/^(https?:)\\/\\/([^\\/?#]+)([^?#]*)/i);
            this._raw = s;
            this._protocol = m ? m[1].replace(':', '') : 'https';
            this._host = m ? m[2] : '';
            this._path = m ? (m[3] || '/') : '/';
            this.host = this._host.split(':')[0];
            this.protocol = this._protocol;
            this.path = this._path;
            this.getHost = function() { return this.host; };
            this.getProtocol = function() { return this.protocol; };
            this.getPath = function() { return this.path; };
            this.openConnection = function() {
              var targetUrl = this._raw;
              var conn = {
                _method: 'GET',
                _headers: {},
                _connectTimeout: 15000,
                _readTimeout: 15000,
                _followRedirects: true,
                _resp: null,
                setRequestMethod: function(m) { this._method = String(m || 'GET').toUpperCase(); },
                setConnectTimeout: function(ms) { this._connectTimeout = Number(ms) || 15000; },
                setReadTimeout: function(ms) { this._readTimeout = Number(ms) || 15000; },
                setInstanceFollowRedirects: function(v) { this._followRedirects = Boolean(v); },
                setRequestProperty: function(k, v) { if (k) this._headers[String(k)] = String(v == null ? '' : v); },
                _ensure: function() {
                  if (!this._resp) {
                    var tmo = Math.max(this._connectTimeout, this._readTimeout);
                    this._resp = __legadoDirectHTTP(this._method, targetUrl, this._headers, tmo, this._followRedirects) || { statusCode: 0, body: '', contentType: '', contentLength: -1, headers: {} };
                  }
                  return this._resp;
                },
                getResponseCode: function() { return Number(this._ensure().statusCode) || 0; },
                getContentType: function() { return String(this._ensure().contentType || ''); },
                getContentLength: function() {
                  var n = Number(this._ensure().contentLength);
                  return isNaN(n) ? -1 : n;
                },
                getHeaderField: function(k) {
                  var h = this._ensure().headers || {};
                  return h[String(k || '').toLowerCase()] || '';
                },
                getInputStream: function() {
                  return { _text: String(this._ensure().body || '') };
                },
                disconnect: function() { this._resp = null; }
              };
              return conn;
            };
            this.toString = function() { return this._raw; };
          }
        }
      },
      okhttp3: {
        HttpUrl: {
          __javaSimpleName: 'HttpUrl',
          parse: function(u) {
            var s = String(u || '');
            return {
              topPrivateDomain: function() {
                var d = __legadoTopPrivateDomain(s);
                return d ? d : null;
              }
            };
          }
        }
      },
      javax: {
        crypto: {
          spec: {
            SecretKeySpec: function(keyBytes, algo) {
              this.keyBytes = keyBytes;
              this.algo = algo;
            },
            IvParameterSpec: function(ivBytes) {
              this.ivBytes = ivBytes;
            },
            GCMParameterSpec: function(tLen, ivBytes) {
              this.tLen = tLen;
              this.ivBytes = ivBytes;
            }
          },
          Cipher: {
            ENCRYPT_MODE: 1,
            DECRYPT_MODE: 2,
            getInstance: function(transformation) {
              return {
                _transformation: String(transformation || ''),
                _mode: 2,
                _keySpec: null,
                _paramSpec: null,
                init: function(mode, keySpec, paramSpec) {
                  this._mode = mode;
                  this._keySpec = keySpec;
                  this._paramSpec = paramSpec;
                },
                doFinal: function(inputBytes) {
                  var upper = this._transformation.toUpperCase();
                  var keyBytes = this._keySpec ? this._keySpec.keyBytes : [];
                  var ivBytes = (this._paramSpec && this._paramSpec.ivBytes != null) ? this._paramSpec.ivBytes : [];
                  var tLen = (this._paramSpec && this._paramSpec.tLen) ? this._paramSpec.tLen : 128;
                  if (upper.indexOf('GCM') >= 0) {
                    if (this._mode === 1) {
                      var sealed = __legadoAesGcmSeal(keyBytes, ivBytes, inputBytes, tLen);
                      if (sealed == null) throw new Error('AES-GCM encrypt failed');
                      return sealed;
                    }
                    var opened = __legadoAesGcmOpen(keyBytes, ivBytes, inputBytes, tLen);
                    if (opened == null) throw new Error('AES-GCM decrypt failed');
                    return opened;
                  }
                  if (upper.indexOf('AES') >= 0 || upper.indexOf('DES') >= 0) {
                    var out = __legadoSymmetricCryptBytes(
                      inputBytes,
                      keyBytes,
                      ivBytes,
                      this._transformation,
                      this._mode === 2
                    );
                    if (!out) throw new Error('Cipher failed: ' + this._transformation);
                    return out;
                  }
                  throw new Error('Unsupported Cipher: ' + this._transformation);
                }
              };
            }
          }
        }
      }
    };
    (function() {
      var named = [
        [Packages.android.util.Base64, 'Base64'],
        [Packages.java.lang.Thread, 'Thread'],
        [Packages.java.lang.System, 'System'],
        [Packages.java.lang.String, 'String'],
        [Packages.java.util.Arrays, 'Arrays'],
        [Packages.java.net.URL, 'URL'],
        [Packages.okhttp3.HttpUrl, 'HttpUrl']
      ];
      for (var i = 0; i < named.length; i++) {
        try {
          Object.defineProperty(named[i][0], '__javaSimpleName', { value: named[i][1], enumerable: false, configurable: true });
        } catch (_) {}
      }
      if (typeof String.fromCharCode === 'function') Packages.java.lang.String.fromCharCode = String.fromCharCode;
      if (typeof String.fromCodePoint === 'function') Packages.java.lang.String.fromCodePoint = String.fromCodePoint;
      if (typeof String.raw === 'function') Packages.java.lang.String.raw = String.raw;
    })();
    var javaImporter = function() {
      var importer = {};
      function importClass(cls) {
        if (!cls || (typeof cls !== 'object' && typeof cls !== 'function')) {
          throw new TypeError('Invalid Java class');
        }
        var name = cls.__javaSimpleName || cls.name;
        if (name) {
          importer[name] = cls;
        }
      }
      function importPackage(pkg) {
        if (!pkg || typeof pkg !== 'object') return;
        for (var k in pkg) {
          if (Object.prototype.hasOwnProperty.call(pkg, k)) {
            importer[k] = pkg[k];
          }
        }
      }
      Object.defineProperty(importer, 'importClass', { value: importClass, enumerable: false, configurable: true });
      Object.defineProperty(importer, 'importPackage', { value: importPackage, enumerable: false, configurable: true });
      for (var i = 0; i < arguments.length; i++) {
        var arg = arguments[i];
        if (!arg) continue;
        if (arg.__javaSimpleName || typeof arg === 'function') importClass(arg);
        else importPackage(arg);
      }
      return importer;
    };
    var JavaImporter = javaImporter;

    // Native SwiftSoup-backed `org.jsoup` shim (`Jsoup.parse`, `Elements`, `Element`)
    function __LegadoJsoupElement(handleId) {
      this.__legadoJsoupElement = true;
      this._id = Number(handleId) || 0;
    }
    __LegadoJsoupElement.prototype.select = function(css) {
      var ids = __legadoJsoupSelect(this._id, String(css == null ? '' : css)) || [];
      var els = new __LegadoJsoupElements();
      for (var i = 0; i < ids.length; i++) els.add(new __LegadoJsoupElement(ids[i]));
      return els;
    };
    __LegadoJsoupElement.prototype.selectFirst = function(css) {
      return this.select(css).first();
    };
    __LegadoJsoupElement.prototype.text = function() {
      return __legadoJsoupText(this._id);
    };
    __LegadoJsoupElement.prototype.html = function() {
      return __legadoJsoupHtml(this._id);
    };
    __LegadoJsoupElement.prototype.outerHtml = function() {
      return __legadoJsoupOuterHtml(this._id);
    };
    __LegadoJsoupElement.prototype.tagName = function() {
      return __legadoJsoupTagName(this._id);
    };
    __LegadoJsoupElement.prototype.attr = function(key, value) {
      if (arguments.length >= 2) {
        __legadoJsoupAttrSet(this._id, String(key == null ? '' : key), String(value == null ? '' : value));
        return this;
      }
      return __legadoJsoupAttrGet(this._id, String(key == null ? '' : key));
    };
    __LegadoJsoupElement.prototype.hasAttr = function(key) {
      return __legadoJsoupAttrGet(this._id, String(key == null ? '' : key)).length > 0;
    };
    __LegadoJsoupElement.prototype.toString = function() {
      return this.outerHtml();
    };

    function __LegadoJsoupElements(initial) {
      this.__legadoJsoupElements = true;
      this._items = [];
      if (Array.isArray(initial)) {
        for (var i = 0; i < initial.length; i++) this._items.push(initial[i]);
      }
    }
    __LegadoJsoupElements.prototype.size = function() { return this._items.length; };
    __LegadoJsoupElements.prototype.isEmpty = function() { return this._items.length === 0; };
    __LegadoJsoupElements.prototype.get = function(i) {
      var idx = Number(i);
      return (idx >= 0 && idx < this._items.length) ? this._items[idx] : null;
    };
    __LegadoJsoupElements.prototype.first = function() {
      return this._items.length > 0 ? this._items[0] : null;
    };
    __LegadoJsoupElements.prototype.last = function() {
      return this._items.length > 0 ? this._items[this._items.length - 1] : null;
    };
    __LegadoJsoupElements.prototype.add = function(el) {
      if (el != null) this._items.push(el);
      return true;
    };
    __LegadoJsoupElements.prototype.addAll = function(other) {
      if (!other) return false;
      var n = typeof other.size === 'function' ? other.size() : (other.length || 0);
      for (var i = 0; i < n; i++) {
        var item = typeof other.get === 'function' ? other.get(i) : other[i];
        if (item != null) this._items.push(item);
      }
      return n > 0;
    };
    __LegadoJsoupElements.prototype.select = function(css) {
      var out = new __LegadoJsoupElements();
      var seen = {};
      for (var i = 0; i < this._items.length; i++) {
        var matched = this._items[i].select(css);
        for (var j = 0; j < matched.size(); j++) {
          var el = matched.get(j);
          if (el && !seen[el._id]) { seen[el._id] = 1; out.add(el); }
        }
      }
      return out;
    };
    __LegadoJsoupElements.prototype.text = function() {
      var parts = [];
      for (var i = 0; i < this._items.length; i++) parts.push(this._items[i].text());
      return parts.join(' ');
    };
    __LegadoJsoupElements.prototype.html = function() {
      var parts = [];
      for (var i = 0; i < this._items.length; i++) parts.push(this._items[i].html());
      return parts.join('\\n');
    };
    __LegadoJsoupElements.prototype.outerHtml = function() {
      var parts = [];
      for (var i = 0; i < this._items.length; i++) parts.push(this._items[i].outerHtml());
      return parts.join('\\n');
    };
    __LegadoJsoupElements.prototype.attr = function(key, value) {
      if (arguments.length >= 2) {
        for (var i = 0; i < this._items.length; i++) this._items[i].attr(key, value);
        return this;
      }
      return this._items.length > 0 ? this._items[0].attr(key) : '';
    };
    __LegadoJsoupElements.prototype.toOuterHtmlArray = function() {
      var arr = [];
      for (var i = 0; i < this._items.length; i++) arr.push(this._items[i].outerHtml());
      return arr;
    };
    __LegadoJsoupElements.prototype.toString = function() {
      return this.outerHtml();
    };

    var org = {
      jsoup: {
        Jsoup: {
          __javaSimpleName: 'Jsoup',
          parse: function(html, baseUri) {
            var id = __legadoJsoupParse(String(html == null ? '' : html), String(baseUri == null ? '' : baseUri));
            return new __LegadoJsoupElement(id);
          }
        },
        select: {
          Elements: __LegadoJsoupElements
        },
        nodes: {
          Element: __LegadoJsoupElement
        }
      }
    };
    Packages.org = org;
    """

    // MARK: - Binary / Crypto Helpers

    static func topPrivateDomain(for urlString: String) -> String {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased(), !host.isEmpty else {
            return ""
        }
        return PublicSuffixList.effectiveTLDPlusOne(host) ?? ""
    }

    static func convertChineseScript(_ text: String, toTraditional: Bool) -> String {
        guard !text.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        let transform = (toTraditional ? "Hans-Hant" : "Hant-Hans") as CFString
        CFStringTransform(mutable, nil, transform, false)
        return mutable as String
    }

    private static func normalizedAESKey(_ rawKey: Data) -> Data {
        let keySize: Int
        if rawKey.count <= kCCKeySizeAES128 {
            keySize = kCCKeySizeAES128
        } else if rawKey.count <= kCCKeySizeAES192 {
            keySize = kCCKeySizeAES192
        } else {
            keySize = kCCKeySizeAES256
        }
        if rawKey.count == keySize { return rawKey }
        if rawKey.count < keySize {
            var padded = rawKey
            padded.append(Data(repeating: 0, count: keySize - rawKey.count))
            return padded
        }
        return Data(rawKey.prefix(keySize))
    }

    private static func normalizedAESGCMNonce(_ rawIV: Data) -> Data {
        if rawIV.count >= 12 { return rawIV }
        var padded = rawIV
        padded.append(Data(repeating: 0, count: 12 - rawIV.count))
        return padded
    }

    static func aesGcmEncryptBytes(key: Data, iv: Data, plaintext: Data, tagBitLength: Int = 128) -> Data? {
        guard tagBitLength == 128 else { return nil }
        do {
            let symKey = SymmetricKey(data: normalizedAESKey(key))
            let nonce = try AES.GCM.Nonce(data: normalizedAESGCMNonce(iv))
            let sealed = try AES.GCM.seal(plaintext, using: symKey, nonce: nonce)
            var combined = Data()
            combined.reserveCapacity(sealed.ciphertext.count + sealed.tag.count)
            combined.append(sealed.ciphertext)
            combined.append(sealed.tag)
            return combined
        } catch {
            return nil
        }
    }

    static func aesGcmDecryptBytesOptional(key: Data, iv: Data, combinedCipherAndTag: Data, tagBitLength: Int = 128) -> Data? {
        let tagLen = max(12, tagBitLength / 8)
        guard tagBitLength == 128, combinedCipherAndTag.count >= tagLen else { return nil }
        let cipherCount = combinedCipherAndTag.count - tagLen
        let ciphertext = combinedCipherAndTag.prefix(cipherCount)
        let tag = combinedCipherAndTag.suffix(tagLen)
        do {
            let symKey = SymmetricKey(data: normalizedAESKey(key))
            let nonce = try AES.GCM.Nonce(data: normalizedAESGCMNonce(iv))
            let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(sealedBox, using: symKey)
        } catch {
            return nil
        }
    }

    static func aesGcmDecryptBytes(key: Data, iv: Data, combinedCipherAndTag: Data, tagBitLength: Int = 128) -> Data {
        aesGcmDecryptBytesOptional(key: key, iv: iv, combinedCipherAndTag: combinedCipherAndTag, tagBitLength: tagBitLength) ?? Data()
    }

    static func hexDecodeToString(_ hex: String) -> String {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2, clean.count % 2 == 0 else { return "" }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return "" }
            bytes.append(byte)
            idx = next
        }
        return String(data: Data(bytes), encoding: .utf8) ?? ""
    }

    static func decodeDataHTMLURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("data:text/html"),
              let commaIdx = trimmed.firstIndex(of: ",") else {
            return nil
        }
        let meta = trimmed[..<commaIdx].lowercased()
        let payload = String(trimmed[trimmed.index(after: commaIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if meta.contains(";base64") {
            let cleaned = payload
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: " ", with: "")
            guard let data = Data(base64Encoded: cleaned),
                  let html = String(data: data, encoding: .utf8) else {
                return nil
            }
            return html
        }
        return payload.removingPercentEncoding ?? payload
    }

    static func aesCryptBase64(input: String, key: String, iv: String, transformation: String, decrypt: Bool) -> String {
        symmetricCryptBase64(input: input, key: key, iv: iv, transformation: transformation, decrypt: decrypt)
    }

    /// Supports AES (ECB/CBC/CTR/GCM), single DES (`DES/CBC/PKCS5Padding`), and 3DES/DESede (`DESede/CBC/PKCS5Padding`, `ECB`, `NoPadding`).
    static func symmetricCryptBase64(input: String, key: String, iv: String, transformation: String, decrypt: Bool) -> String {
        symmetricCryptBase64(input: input, keyData: Data(key.utf8), ivData: Data(iv.utf8), transformation: transformation, decrypt: decrypt)
    }

    static func symmetricCryptBase64(input: String, keyData: Data, ivData: Data, transformation: String, decrypt: Bool) -> String {
        let inputData: Data
        if decrypt {
            guard let decoded = Data(base64Encoded: input.trimmingCharacters(in: .whitespacesAndNewlines), options: .ignoreUnknownCharacters) else {
                return ""
            }
            inputData = decoded
        } else {
            inputData = Data(input.utf8)
        }
        return symmetricCryptData(inputData, keyData: keyData, ivData: ivData, transformation: transformation, decrypt: decrypt)
    }

    static func symmetricCryptData(_ inputData: Data, key: String, iv: String, transformation: String, decrypt: Bool) -> String {
        symmetricCryptData(inputData, keyData: Data(key.utf8), ivData: Data(iv.utf8), transformation: transformation, decrypt: decrypt)
    }

    static func symmetricCryptData(_ inputData: Data, keyData: Data, ivData: Data, transformation: String, decrypt: Bool) -> String {
        guard let outData = symmetricCryptRawBytes(
            inputData,
            keyData: keyData,
            ivData: ivData,
            transformation: transformation,
            decrypt: decrypt
        ) else {
            return ""
        }
        if decrypt {
            return String(data: outData, encoding: .utf8) ?? ""
        } else {
            return outData.base64EncodedString()
        }
    }

    static func symmetricCryptRawBytes(_ inputData: Data, keyData rawKey: Data, ivData rawIV: Data, transformation: String, decrypt: Bool) -> Data? {
        let upper = transformation.uppercased()
        let is3DES = upper.contains("DESEDE") || upper.contains("3DES") || upper.contains("TRIPLEDES")
        let isDES = !is3DES && (upper == "DES" || upper.hasPrefix("DES/"))

        if !is3DES && !isDES && upper.contains("GCM") {
            return decrypt
                ? aesGcmDecryptBytesOptional(key: rawKey, iv: rawIV, combinedCipherAndTag: inputData)
                : aesGcmEncryptBytes(key: rawKey, iv: rawIV, plaintext: inputData)
        }

        let algorithm: CCAlgorithm
        let keySize: Int
        let blockSize: Int

        var paddedKey = rawKey

        if is3DES {
            algorithm = CCAlgorithm(kCCAlgorithm3DES)
            keySize = kCCKeySize3DES
            blockSize = kCCBlockSize3DES
            if paddedKey.count < keySize {
                paddedKey.append(Data(repeating: 0, count: keySize - paddedKey.count))
            } else if paddedKey.count > keySize {
                paddedKey = Data(paddedKey.prefix(keySize))
            }
        } else if isDES {
            algorithm = CCAlgorithm(kCCAlgorithmDES)
            keySize = kCCKeySizeDES
            blockSize = kCCBlockSizeDES
            if paddedKey.count < keySize {
                paddedKey.append(Data(repeating: 0, count: keySize - paddedKey.count))
            } else if paddedKey.count > keySize {
                paddedKey = Data(paddedKey.prefix(keySize))
            }
        } else {
            algorithm = CCAlgorithm(kCCAlgorithmAES)
            blockSize = kCCBlockSizeAES128
            paddedKey = normalizedAESKey(rawKey)
            keySize = paddedKey.count
        }

        if upper.contains("CTR") {
            var ivData = rawIV
            if ivData.count < blockSize {
                ivData.append(Data(repeating: 0, count: blockSize - ivData.count))
            } else if ivData.count > blockSize {
                ivData = Data(ivData.prefix(blockSize))
            }

            var cryptor: CCCryptorRef?
            let createStatus = paddedKey.withUnsafeBytes { keyPtr in
                ivData.withUnsafeBytes { ivPtr in
                    CCCryptorCreateWithMode(
                        CCOperation(decrypt ? kCCDecrypt : kCCEncrypt),
                        CCMode(kCCModeCTR),
                        algorithm,
                        CCPadding(ccNoPadding),
                        ivPtr.baseAddress,
                        keyPtr.baseAddress,
                        keySize,
                        nil,
                        0,
                        0,
                        CCModeOptions(kCCModeOptionCTR_BE),
                        &cryptor
                    )
                }
            }
            guard createStatus == kCCSuccess, let activeCryptor = cryptor else { return nil }
            defer { CCCryptorRelease(activeCryptor) }

            let outCapacity = inputData.count + blockSize
            var outBytes = [UInt8](repeating: 0, count: outCapacity)
            var updateMoved: size_t = 0
            let updateStatus = inputData.withUnsafeBytes { dataPtr in
                CCCryptorUpdate(
                    activeCryptor,
                    dataPtr.baseAddress,
                    inputData.count,
                    &outBytes,
                    outCapacity,
                    &updateMoved
                )
            }
            guard updateStatus == kCCSuccess else { return nil }

            var finalMoved: size_t = 0
            let finalStatus = outBytes.withUnsafeMutableBytes { outPtr in
                let tailPtr = outPtr.baseAddress?.advanced(by: updateMoved)
                return CCCryptorFinal(
                    activeCryptor,
                    tailPtr,
                    outCapacity - updateMoved,
                    &finalMoved
                )
            }
            guard finalStatus == kCCSuccess else { return nil }
            return Data(bytes: outBytes, count: updateMoved + finalMoved)
        }

        let isECB = upper.contains("ECB")
        let isCBC = upper.contains("CBC") || (!isECB && !rawIV.isEmpty)
        let noPadding = upper.contains("NOPADDING")
        var options: CCOptions = noPadding ? 0 : CCOptions(kCCOptionPKCS7Padding)
        if !isCBC {
            options |= CCOptions(kCCOptionECBMode)
        }

        var ivData = rawIV
        if isCBC {
            if ivData.count < blockSize {
                ivData.append(Data(repeating: 0, count: blockSize - ivData.count))
            } else if ivData.count > blockSize {
                ivData = Data(ivData.prefix(blockSize))
            }
        }

        let outCapacity = inputData.count + blockSize
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status = paddedKey.withUnsafeBytes { keyPtr in
            inputData.withUnsafeBytes { dataPtr in
                ivData.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(decrypt ? kCCDecrypt : kCCEncrypt),
                        algorithm,
                        options,
                        keyPtr.baseAddress,
                        keySize,
                        isCBC ? ivPtr.baseAddress : nil,
                        dataPtr.baseAddress,
                        inputData.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }

        guard status == kCCSuccess else { return nil }
        return Data(bytes: outBytes, count: outLength)
    }

    static func encodeStringBytes(_ text: String, charset: String) -> [Int] {
        let cs = charset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let data: Data
        if cs.contains("gb") {
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            data = text.data(using: String.Encoding(rawValue: gbEnc)) ?? Data(text.utf8)
        } else if cs == "iso-8859-1" || cs == "latin1" {
            data = text.data(using: .isoLatin1) ?? Data(text.utf8)
        } else if cs == "utf-16" || cs == "utf16" {
            data = text.data(using: .utf16) ?? Data(text.utf8)
        } else if cs == "utf-16be" {
            data = text.data(using: .utf16BigEndian) ?? Data(text.utf8)
        } else if cs == "utf-16le" {
            data = text.data(using: .utf16LittleEndian) ?? Data(text.utf8)
        } else {
            data = Data(text.utf8)
        }
        return data.map { Int($0) }
    }

    static func percentEncode(_ text: String, charset: String) -> String {
        let cs = charset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cs.isEmpty || cs == "utf-8" || cs == "utf8" {
            return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        }
        let bytes = encodeStringBytes(text, charset: cs)
        let hex = Array("0123456789ABCDEF".utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 3)
        for raw in bytes {
            let byte = UInt8(truncatingIfNeeded: raw)
            let isUnreserved = (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || (byte >= 0x30 && byte <= 0x39)
                || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E
            if isUnreserved {
                out.append(byte)
            } else {
                out.append(0x25)
                out.append(hex[Int(byte >> 4)])
                out.append(hex[Int(byte & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static let maxJSByteArrayLength = 16 * 1024 * 1024

    /// Extracts raw bytes from a JS numeric `Array` (`[NSNumber]`), TypedArray (`Uint8Array`, `Int8Array`, etc.),
    /// `DataView`, or `ArrayBuffer`, returning `nil` for strings or non-byte objects.
    static func jsBytesToData(_ value: JSValue?) -> Data? {
        guard let value, !value.isUndefined, !value.isNull else { return nil }
        if value.isString || value.isNumber || value.isBoolean { return nil }
        guard value.isObject else { return nil }

        if value.isArray {
            if let nums = value.toObject() as? [NSNumber] {
                guard nums.count <= maxJSByteArrayLength else { return nil }
                return Data(nums.map { UInt8(truncatingIfNeeded: $0.intValue) })
            }
            guard let arr = value.toArray(), arr.count <= maxJSByteArrayLength else { return nil }
            var out = [UInt8]()
            out.reserveCapacity(arr.count)
            for item in arr {
                guard let num = item as? NSNumber else { return nil }
                out.append(UInt8(truncatingIfNeeded: num.intValue))
            }
            return Data(out)
        }

        let ctorName = value.objectForKeyedSubscript("constructor")?.objectForKeyedSubscript("name")?.toString() ?? ""
        if ctorName == "ArrayBuffer",
           let ctx = value.context,
           let uint8Ctor = ctx.objectForKeyedSubscript("Uint8Array"),
           let view = uint8Ctor.construct(withArguments: [value]) {
            let len = Int(view.objectForKeyedSubscript("length")?.toInt32() ?? 0)
            guard len >= 0, len <= maxJSByteArrayLength else { return nil }
            var out = [UInt8]()
            out.reserveCapacity(len)
            for i in 0..<len {
                out.append(UInt8(truncatingIfNeeded: view.atIndex(i).toInt32()))
            }
            return Data(out)
        }

        let isTypedView = ctorName == "Uint8Array"
            || ctorName == "Int8Array"
            || ctorName == "Uint8ClampedArray"
            || (value.hasProperty("buffer") && value.hasProperty("byteLength") && value.hasProperty("byteOffset"))
        if isTypedView {
            let bytesPerElement = Int(value.objectForKeyedSubscript("BYTES_PER_ELEMENT")?.toInt32() ?? 0)
            if bytesPerElement == 1 {
                let len = Int(value.objectForKeyedSubscript("length")?.toInt32() ?? 0)
                guard len >= 0, len <= maxJSByteArrayLength else { return nil }
                var out = [UInt8]()
                out.reserveCapacity(len)
                for i in 0..<len {
                    out.append(UInt8(truncatingIfNeeded: value.atIndex(i).toInt32()))
                }
                return Data(out)
            }
            if let ctx = value.context,
               let uint8Ctor = ctx.objectForKeyedSubscript("Uint8Array"),
               let buffer = value.objectForKeyedSubscript("buffer"),
               let offset = value.objectForKeyedSubscript("byteOffset"),
               let byteLen = value.objectForKeyedSubscript("byteLength"),
               let view = uint8Ctor.construct(withArguments: [buffer, offset, byteLen]) {
                let len = Int(view.objectForKeyedSubscript("length")?.toInt32() ?? 0)
                guard len >= 0, len <= maxJSByteArrayLength else { return nil }
                var out = [UInt8]()
                out.reserveCapacity(len)
                for i in 0..<len {
                    out.append(UInt8(truncatingIfNeeded: view.atIndex(i).toInt32()))
                }
                return Data(out)
            }
        }

        return nil
    }

    /// Decodes a JS key or IV argument as raw bytes when given a byte array / TypedArray / ArrayBuffer,
    /// falling back to UTF-8 string bytes otherwise.
    static func jsKeyOrIVToData(_ value: JSValue?) -> Data {
        guard let value, !value.isUndefined, !value.isNull else { return Data() }
        if let bytes = jsBytesToData(value) {
            return bytes
        }
        return Data(jsValueToString(value).utf8)
    }

    static func jsValueToString(_ value: JSValue?) -> String {
        guard let value, !value.isUndefined, !value.isNull else { return "" }
        if value.isString { return value.toString() ?? "" }
        if value.isObject {
            if value.objectForKeyedSubscript("__legadoJsoupElements")?.toBool() == true,
               let outerArr = value.invokeMethod("toOuterHtmlArray", withArguments: [])?.toArray() as? [String],
               let data = try? JSONSerialization.data(withJSONObject: outerArr),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
            if value.objectForKeyedSubscript("__legadoJsoupElement")?.toBool() == true,
               let html = value.invokeMethod("outerHtml", withArguments: [])?.toString() {
                return html
            }
            if let obj = value.toObject(),
               JSONSerialization.isValidJSONObject(obj),
               let data = try? JSONSerialization.data(withJSONObject: obj),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
        }
        return value.toString() ?? ""
    }
}
