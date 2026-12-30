import Foundation

public struct SystemProxyRoute: Equatable, Sendable {
    public var ytDlpProxy: String
    public var httpProxy: String
    public var httpsProxy: String
    public var allProxy: String
    public var noProxy: String

    public init(ytDlpProxy: String = "", httpProxy: String = "", httpsProxy: String = "", allProxy: String = "", noProxy: String = "") {
        self.ytDlpProxy = ytDlpProxy
        self.httpProxy = httpProxy
        self.httpsProxy = httpsProxy
        self.allProxy = allProxy
        self.noProxy = noProxy
    }
}

private final class PACScriptCache: @unchecked Sendable {
    static let shared = PACScriptCache()

    private let lock = NSLock()
    private var entries: [String: (script: String, fetchedAt: Date)] = [:]
    private let ttl: TimeInterval = 300

    func cachedScript(for urlString: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[urlString], Date().timeIntervalSince(entry.fetchedAt) < ttl else { return nil }
        return entry.script
    }

    func store(script: String, for urlString: String) {
        lock.lock()
        entries[urlString] = (script, Date())
        lock.unlock()
    }
}

public enum SystemProxyResolver {
    public static func liveSettings() -> [String: Any] {
        guard let unmanaged = CFNetworkCopySystemProxySettings() else { return [:] }
        let dict = unmanaged.takeRetainedValue() as NSDictionary
        return dict as? [String: Any] ?? [:]
    }

    public static func resolve(
        for targetURL: URL?,
        settings: [String: Any]? = nil,
        pacScriptProvider: (@Sendable (URL) async throws -> String)? = nil
    ) async -> SystemProxyRoute {
        let resolvedSettings = settings ?? liveSettings()
        if isPACEnabled(resolvedSettings),
           let pacURL = pacURL(from: resolvedSettings),
           let evaluationURL = targetURL ?? URL(string: "https://example.com") {
            if let script = try? await loadPACScript(
                url: pacURL,
                urlString: (resolvedSettings["ProxyAutoConfigURLString"] as? String) ?? "",
                provider: pacScriptProvider
            ) {
                let evaluated = await withTaskGroup(of: SystemProxyRoute?.self) { group -> SystemProxyRoute? in
                    group.addTask {
                        evaluatePACScript(script, settings: resolvedSettings, targetURL: evaluationURL)
                    }
                    group.addTask {
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        return nil
                    }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
                if let evaluated { return evaluated }
            }
        }
        return fixedRoute(for: targetURL, settings: resolvedSettings)
    }

    public static func fixedRoute(for targetURL: URL?, settings: [String: Any]? = nil) -> SystemProxyRoute {
        let resolvedSettings = settings ?? liveSettings()
        let noProxy = bypassListString(from: resolvedSettings)
        let probeURL = targetURL ?? URL(string: "https://example.com")!

        let targetEntries = proxyEntries(for: probeURL, settings: resolvedSettings)
        let ytDlpProxy = firstProxyURLEntry(in: targetEntries) ?? ""

        let httpURL = schemeVariantURL(of: probeURL, scheme: "http")
        let httpsURL = schemeVariantURL(of: probeURL, scheme: "https")
        let httpEntries = proxyEntries(for: httpURL, settings: resolvedSettings)
        let httpsEntries = proxyEntries(for: httpsURL, settings: resolvedSettings)

        let httpProxy = firstHTTPProxyURLEntry(in: httpEntries) ?? ""
        let httpsProxy = firstHTTPProxyURLEntry(in: httpsEntries) ?? ""
        var allProxy = ""
        if httpProxy.isEmpty || httpsProxy.isEmpty {
            allProxy = firstSOCKSProxyURLEntry(in: targetEntries + httpEntries + httpsEntries) ?? ""
        }

        return SystemProxyRoute(
            ytDlpProxy: ytDlpProxy,
            httpProxy: httpProxy,
            httpsProxy: httpsProxy,
            allProxy: allProxy,
            noProxy: noProxy
        )
    }

    static func evaluatePACScript(_ script: String, settings: [String: Any], targetURL: URL) -> SystemProxyRoute? {
        guard let targetEntries = runPACScript(script, for: targetURL) else { return nil }
        let httpURL = schemeVariantURL(of: targetURL, scheme: "http")
        let httpsURL = schemeVariantURL(of: targetURL, scheme: "https")
        let httpEntries = (httpURL != targetURL ? runPACScript(script, for: httpURL) : nil) ?? targetEntries
        let httpsEntries = (httpsURL != targetURL ? runPACScript(script, for: httpsURL) : nil) ?? targetEntries

        let ytDlpProxy = firstProxyURLEntry(in: targetEntries) ?? ""
        let httpProxy = firstHTTPProxyURLEntry(in: httpEntries) ?? ""
        let httpsProxy = firstHTTPProxyURLEntry(in: httpsEntries) ?? ""
        var allProxy = ""
        if httpProxy.isEmpty || httpsProxy.isEmpty {
            allProxy = firstSOCKSProxyURLEntry(in: targetEntries + httpEntries + httpsEntries) ?? ""
        }

        return SystemProxyRoute(
            ytDlpProxy: ytDlpProxy,
            httpProxy: httpProxy,
            httpsProxy: httpsProxy,
            allProxy: allProxy,
            noProxy: bypassListString(from: settings)
        )
    }

    private static func isPACEnabled(_ settings: [String: Any]) -> Bool {
        guard let raw = settings["ProxyAutoConfigEnable"] else { return false }
        if let number = raw as? NSNumber { return number.intValue != 0 }
        if let value = raw as? Bool { return value }
        return false
    }

    private static func pacURL(from settings: [String: Any]) -> URL? {
        guard let raw = settings["ProxyAutoConfigURLString"] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil { return url }
        return URL(fileURLWithPath: trimmed)
    }

    private static func loadPACScript(
        url: URL,
        urlString: String,
        provider: (@Sendable (URL) async throws -> String)? = nil
    ) async throws -> String {
        if let provider {
            return try await provider(url)
        }
        if url.isFileURL {
            return try String(contentsOf: url, encoding: .utf8)
        }
        let cacheKey = urlString.isEmpty ? url.absoluteString : urlString
        if let cached = PACScriptCache.shared.cachedScript(for: cacheKey) {
            return cached
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw URLError(.cannotDecodeRawData)
        }
        PACScriptCache.shared.store(script: script, for: cacheKey)
        return script
    }

    private static func runPACScript(_ script: String, for url: URL) -> [[String: Any]]? {
        var error: Unmanaged<CFError>? = nil
        guard let unmanaged = CFNetworkCopyProxiesForAutoConfigurationScript(script as CFString, url as CFURL, &error) else {
            if let error { _ = error.takeRetainedValue() }
            return nil
        }
        let array = unmanaged.takeRetainedValue() as NSArray
        return array.compactMap { $0 as? [String: Any] }
    }

    private static func proxyEntries(for url: URL, settings: [String: Any]) -> [[String: Any]] {
        let unmanaged = CFNetworkCopyProxiesForURL(url as CFURL, settings as CFDictionary)
        let array = unmanaged.takeRetainedValue() as NSArray
        return array.compactMap { $0 as? [String: Any] }
    }

    private static func schemeVariantURL(of url: URL, scheme: String) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        return components?.url ?? url
    }

    private static func firstProxyURLEntry(in entries: [[String: Any]]) -> String? {
        for entry in entries {
            guard let type = entry[kCFProxyTypeKey as String] as? String else { continue }
            if type == kCFProxyTypeNone as String {
                return nil
            }
            if type == kCFProxyTypeHTTP as String || type == kCFProxyTypeHTTPS as String {
                return httpProxyURLString(from: entry)
            }
            if type == kCFProxyTypeSOCKS as String {
                return socksProxyURLString(from: entry)
            }
        }
        return nil
    }

    private static func firstHTTPProxyURLEntry(in entries: [[String: Any]]) -> String? {
        for entry in entries {
            guard let type = entry[kCFProxyTypeKey as String] as? String else { continue }
            if type == kCFProxyTypeNone as String { return nil }
            if type == kCFProxyTypeHTTP as String || type == kCFProxyTypeHTTPS as String {
                if let url = httpProxyURLString(from: entry) { return url }
            }
        }
        return nil
    }

    private static func firstSOCKSProxyURLEntry(in entries: [[String: Any]]) -> String? {
        for entry in entries where (entry[kCFProxyTypeKey as String] as? String) == (kCFProxyTypeSOCKS as String) {
            if let url = socksProxyURLString(from: entry) { return url }
        }
        return nil
    }

    private static func httpProxyURLString(from entry: [String: Any]) -> String? {
        guard let host = entry[kCFProxyHostNameKey as String] as? String, !host.isEmpty else { return nil }
        let port = (entry[kCFProxyPortNumberKey as String] as? NSNumber)?.intValue ?? (entry[kCFProxyPortNumberKey as String] as? Int) ?? 8080
        guard port > 0, port <= 65535 else { return nil }
        return "http://\(formatHost(host)):\(port)"
    }

    private static func socksProxyURLString(from entry: [String: Any]) -> String? {
        guard let host = entry[kCFProxyHostNameKey as String] as? String, !host.isEmpty else { return nil }
        let port = (entry[kCFProxyPortNumberKey as String] as? NSNumber)?.intValue ?? (entry[kCFProxyPortNumberKey as String] as? Int) ?? 1080
        guard port > 0, port <= 65535 else { return nil }
        let version = entry[kCFStreamPropertySOCKSVersion as String] as? String
        let scheme = version == (kCFStreamSocketSOCKSVersion4 as String) ? "socks4" : "socks5"
        return "\(scheme)://\(formatHost(host)):\(port)"
    }

    private static func formatHost(_ host: String) -> String {
        if host.contains(":") && !host.hasPrefix("[") { return "[\(host)]" }
        return host
    }

    private static func bypassListString(from settings: [String: Any]) -> String {
        guard let list = settings["ExceptionsList"] as? [Any] else { return "" }
        let items = list.compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "<local>" }
        return items.joined(separator: ",")
    }
}
