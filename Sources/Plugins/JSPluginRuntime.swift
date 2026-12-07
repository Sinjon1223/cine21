import Foundation
import JavaScriptCore

public enum JSPluginError: LocalizedError, Sendable {
    case missingFunction(String)
    case exception(String)
    case invalidResult(String)
    case missingManifest
    case blockedHost(String)

    public var errorDescription: String? {
        switch self {
        case .missingFunction(let name): return "Plugin does not define \(name)()."
        case .exception(let message): return "Plugin error: \(message)"
        case .invalidResult(let message): return "Plugin returned an invalid result: \(message)"
        case .missingManifest: return "Plugin script has no `manifest` object (internalName, displayName, mainUrl, allowedDomains)."
        case .blockedHost(let host): return "Plugin tried to contact \(host), which is not in its allowedDomains."
        }
    }
}

/// Tier-3 plugin runtime: one JavaScriptCore context per plugin, driven from a private serial queue.
///
/// Scripts get a small, synchronous standard library:
/// `http.get(url, headers)`, `http.post(url, body, headers)` → `{ status, ok, text, url, headers, json() }`,
/// `console.log`, `atob`, `btoa`. Network access is limited to the plugin's `allowedDomains`.
public final class JSPluginEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cloudstream.jsplugin", qos: .userInitiated)
    private let context: JSContext
    private let logName: String
    // Only read/written on `queue` (or during init, before the engine is shared).
    private var allowedDomains: Set<String>
    private var pendingException: String?

    private static let prelude = #"""
    var console = { log: function() { __native_log(Array.prototype.slice.call(arguments).map(String).join(' ')); } };
    console.error = console.log; console.warn = console.log; console.info = console.log;
    function __wrapResponse(r) {
        r.ok = r.status >= 200 && r.status < 300;
        r.json = function() { return JSON.parse(r.text); };
        return r;
    }
    var http = {
        get: function(url, headers) { return __wrapResponse(__native_request('GET', String(url), null, headers || {})); },
        post: function(url, body, headers) {
            var payload = body == null ? null : (typeof body === 'string' ? body : JSON.stringify(body));
            return __wrapResponse(__native_request('POST', String(url), payload, headers || {}));
        }
    };
    function atob(s) { return __native_atob(String(s)); }
    function btoa(s) { return __native_btoa(String(s)); }
    function __csSettle(v) {
        var out = { done: false };
        if (v && typeof v.then === 'function') {
            v.then(function(r) { out.done = true; out.value = r; },
                   function(e) { out.done = true; out.error = String((e && e.message) || e); });
        } else { out.done = true; out.value = v; }
        return out;
    }
    """#

    public init(script: String, name: String, allowedDomains: Set<String> = []) throws {
        guard let ctx = JSContext() else { throw JSPluginError.exception("Could not create a JavaScript context.") }
        context = ctx
        logName = name
        self.allowedDomains = Set(allowedDomains.map { $0.lowercased() })
        installNativeFunctions()
        context.evaluateScript(Self.prelude)
        if let error = takeException() { throw JSPluginError.exception(error) }
        context.evaluateScript(script)
        if let error = takeException() { throw JSPluginError.exception(error) }
    }

    // MARK: Host allowlist

    public func setAllowedDomains(_ domains: [String]) {
        queue.sync { allowedDomains = Set(domains.map { $0.lowercased() }) }
    }

    /// Exact host or any subdomain of an allowed domain; `"*"` allows every host.
    public func isHostAllowed(_ url: URL) -> Bool {
        queue.sync { Self.isHostAllowed(url, in: allowedDomains) }
    }

    static func isHostAllowed(_ url: URL, in domains: Set<String>) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else { return false }
        if domains.contains("*") { return true }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: Calling into JavaScript

    /// Evaluates an expression and returns its value as JSON (`null` when undefined).
    public func evaluateJSON(_ expression: String) throws -> Data {
        try queue.sync {
            let value = context.evaluateScript(expression)
            if let error = takeException() { throw JSPluginError.exception(error) }
            return try stringify(value)
        }
    }

    /// Calls a global function and returns its (awaited) result as JSON.
    public func callJSON(_ function: String, _ arguments: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            queue.async { [self] in
                do {
                    continuation.resume(returning: try invokeSync(function, arguments))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func invokeSync(_ function: String, _ arguments: [String]) throws -> Data {
        pendingException = nil
        guard let fn = context.objectForKeyedSubscript(function), fn.isObject, !fn.isUndefined, !fn.isNull else {
            throw JSPluginError.missingFunction(function)
        }
        let raw = fn.call(withArguments: arguments)
        if let error = takeException() { throw JSPluginError.exception(error) }

        // Supports `async function search(q) { ... }`: all host calls are synchronous, so the promise
        // settles while JavaScriptCore drains its microtask queue at the end of this call.
        let settled = context.objectForKeyedSubscript("__csSettle")?.call(withArguments: [raw as Any])
        if let error = takeException() { throw JSPluginError.exception(error) }
        guard let settled, settled.objectForKeyedSubscript("done")?.toBool() == true else {
            throw JSPluginError.invalidResult("\(function)() returned a promise that never resolved (timers are not supported).")
        }
        if let message = settled.objectForKeyedSubscript("error"), !message.isUndefined, !message.isNull {
            throw JSPluginError.exception(message.toString() ?? "Unknown error")
        }
        return try stringify(settled.objectForKeyedSubscript("value"))
    }

    private func stringify(_ value: JSValue?) throws -> Data {
        guard let value, !value.isUndefined, !value.isNull else { return Data("null".utf8) }
        let json = context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [value])
        if let error = takeException() { throw JSPluginError.invalidResult(error) }
        guard let json, json.isString, let text = json.toString() else {
            throw JSPluginError.invalidResult("value cannot be converted to JSON")
        }
        return Data(text.utf8)
    }

    private func takeException() -> String? {
        if let exception = context.exception {
            context.exception = nil
            pendingException = nil
            return exception.toString()
        }
        defer { pendingException = nil }
        return pendingException
    }

    // MARK: Native functions exposed to scripts

    private func installNativeFunctions() {
        let name = logName
        let log: @convention(block) (String) -> Void = { message in
            print("[Plugin \(name)] \(message)")
        }
        context.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "__native_log" as NSString)

        let request: @convention(block) (String, String, JSValue, JSValue) -> JSValue? = { [weak self] method, urlString, body, headers in
            guard let self, let ctx = JSContext.current() else { return nil }
            do {
                let payload = (body.isNull || body.isUndefined) ? nil : body.toString()
                var headerMap: [String: String] = [:]
                if headers.isObject, let dict = headers.toDictionary() {
                    for (key, value) in dict { headerMap[String(describing: key)] = String(describing: value) }
                }
                let response = try self.performRequest(method: method, urlString: urlString, body: payload, headers: headerMap)
                return JSValue(object: response, in: ctx)
            } catch {
                ctx.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: ctx)
                return JSValue(undefinedIn: ctx)
            }
        }
        context.setObject(unsafeBitCast(request, to: AnyObject.self), forKeyedSubscript: "__native_request" as NSString)

        let atob: @convention(block) (String) -> String = { encoded in
            var cleaned = encoded.filter { !$0.isWhitespace }
            while cleaned.count % 4 != 0 { cleaned.append("=") }
            guard let data = Data(base64Encoded: cleaned) else { return "" }
            return String(data: data, encoding: .isoLatin1) ?? ""
        }
        context.setObject(unsafeBitCast(atob, to: AnyObject.self), forKeyedSubscript: "__native_atob" as NSString)

        let btoa: @convention(block) (String) -> String = { text in
            let data = text.data(using: .isoLatin1) ?? Data(text.utf8)
            return data.base64EncodedString()
        }
        context.setObject(unsafeBitCast(btoa, to: AnyObject.self), forKeyedSubscript: "__native_btoa" as NSString)
    }

    /// Runs on `queue` (called from inside a script), so it may block.
    private func performRequest(method: String, urlString: String, body: String?, headers: [String: String]) throws -> [String: Any] {
        guard let url = URL.lenient(urlString) else {
            throw JSPluginError.exception("Invalid URL: \(urlString)")
        }
        guard Self.isHostAllowed(url, in: allowedDomains) else {
            throw JSPluginError.blockedHost(url.host ?? urlString)
        }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body {
            request.httpBody = Data(body.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                let looksLikeJSON = body.first == "{" || body.first == "["
                request.setValue(looksLikeJSON ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            }
        }

        final class Box: @unchecked Sendable {
            var data: Data?
            var response: URLResponse?
            var error: Error?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            box.data = data
            box.response = response
            box.error = error
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + 35) == .timedOut {
            task.cancel()
            throw JSPluginError.exception("Request timed out: \(url.absoluteString)")
        }
        if let error = box.error { throw error }

        let http = box.response as? HTTPURLResponse
        let data = box.data ?? Data()
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        var responseHeaders: [String: String] = [:]
        for (key, value) in http?.allHeaderFields ?? [:] {
            responseHeaders[String(describing: key).lowercased()] = String(describing: value)
        }
        return [
            "status": http?.statusCode ?? 0,
            "text": text,
            "url": http?.url?.absoluteString ?? url.absoluteString,
            "headers": responseHeaders
        ]
    }
}

/// `manifest` object every JavaScript plugin must declare.
struct JSPluginManifest: Decodable {
    let internalName: String
    let displayName: String
    let mainUrl: URL
    let language: String
    let types: [TvType]
    let allowedDomains: [String]
    let version: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let internalName = c.string("internalName", "name"),
              let main = URL.lenient(c.string("mainUrl", "baseUrl")) else {
            throw JSPluginError.missingManifest
        }
        self.internalName = internalName
        displayName = c.string("displayName", "name") ?? internalName
        mainUrl = main
        language = c.string("language", "lang") ?? "en"
        types = c.strings("types", "tvTypes", "supportedTypes").map { TvType(lenient: $0) }
        var domains = c.strings("allowedDomains", "domains")
        if let host = main.host?.lowercased(), !domains.contains(where: { $0.lowercased() == host }) {
            domains.append(host)
        }
        allowedDomains = domains
        version = c.int("version")
    }
}

/// A `MainAPIProtocol` provider backed by a JavaScript plugin.
public struct JSProvider: MainAPIProtocol {
    let engine: JSPluginEngine
    public let internalName: String
    public let displayName: String
    public let mainUrl: URL
    public let language: String
    public let supportedTypes: Set<TvType>
    public let allowedDomains: [String]
    public let version: Int?

    public static func load(script: String, fallbackName: String) throws -> JSProvider {
        let engine = try JSPluginEngine(script: script, name: fallbackName)
        let manifestData = try engine.evaluateJSON("typeof manifest === 'undefined' ? null : manifest")
        guard let manifest = try? JSONDecoder().decode(JSPluginManifest.self, from: manifestData) else {
            throw JSPluginError.missingManifest
        }
        engine.setAllowedDomains(manifest.allowedDomains)
        return JSProvider(
            engine: engine,
            internalName: manifest.internalName,
            displayName: manifest.displayName,
            mainUrl: manifest.mainUrl,
            language: manifest.language,
            supportedTypes: Set(manifest.types.isEmpty ? [.movie] : manifest.types),
            allowedDomains: manifest.allowedDomains,
            version: manifest.version
        )
    }

    public func fetchHomePage() async throws -> [HomePageList] {
        let data: Data
        do {
            data = try await engine.callJSON("getMainPage", [])
        } catch JSPluginError.missingFunction(_) {
            return [] // getMainPage is optional
        }
        return DTODecode.homeSections(data, providerName: internalName, apiName: displayName, base: mainUrl)
    }

    public func search(query: String) async throws -> [SearchResponse] {
        let data = try await engine.callJSON("search", [query])
        return DTODecode.searchItems(data, apiName: displayName, base: mainUrl)
    }

    public func load(url: URL) async throws -> LoadResponse {
        let data = try await engine.callJSON("load", [url.absoluteString])
        do {
            let dto = try JSONDecoder().decode(DTOLoad.self, from: data)
            return dto.toLoadResponse(requestedUrl: url, apiName: displayName, base: mainUrl)
        } catch {
            throw JSPluginError.invalidResult("load() must return an object with a name and episodes or data.")
        }
    }

    public func loadLinks(data: String) async throws -> LinkBundle {
        let json = try await engine.callJSON("loadLinks", [data])
        let dto = try? JSONDecoder().decode(DTOLinkBundle.self, from: json)
        return dto?.toBundle(defaultSource: displayName, base: mainUrl) ?? LinkBundle(links: [])
    }
}
