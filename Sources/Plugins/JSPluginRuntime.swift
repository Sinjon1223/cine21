import Foundation
import JavaScriptCore

/// Tier-3 Sandboxed JavaScriptCore runtime replacing Android .cs3 DEX loading
public final class JSPluginRuntime: @unchecked Sendable {
    private let allowedHosts: Set<String>

    public init(allowedHosts: Set<String>) {
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
    }

    public func evaluateSearch(script: String, query: String) throws -> [[String: Any]] {
        guard let ctx = JSContext() else { return [] }
        var jsError: String?
        ctx.exceptionHandler = { _, exception in
            jsError = exception?.toString()
        }
        ctx.evaluateScript(script)
        if let err = jsError {
            throw NSError(domain: "JSPluginRuntime", code: 1, userInfo: [NSLocalizedDescriptionKey: err])
        }
        // A missing `search` global is undefined, and calling it would only raise an
        // exception that was previously swallowed. Report it instead.
        guard let fn = ctx.objectForKeyedSubscript("search"), !fn.isUndefined, !fn.isNull else {
            throw NSError(domain: "JSPluginRuntime", code: 2, userInfo: [NSLocalizedDescriptionKey: "Plugin does not define a search(query) function."])
        }
        let value = fn.call(withArguments: [query])
        if let err = jsError {
            throw NSError(domain: "JSPluginRuntime", code: 1, userInfo: [NSLocalizedDescriptionKey: err])
        }
        guard let value, value.isArray,
              let result = value.toArray() as? [[String: Any]] else {
            return []
        }
        return result
    }

    public func isHostAllowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return allowedHosts.contains(host)
    }
}
