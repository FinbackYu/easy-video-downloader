import Foundation

public enum ProxyMode: String, Codable, CaseIterable, Sendable {
    case system
    case manual
    case direct

    public var displayName: String {
        switch self {
        case .system: return "跟随系统代理（推荐）"
        case .manual: return "手动指定代理"
        case .direct: return "不使用代理（直连）"
        }
    }
}

public struct ProxyConfig: Equatable, Sendable {
    public var mode: ProxyMode
    public var manualURL: String

    public init(mode: ProxyMode = .system, manualURL: String = "") {
        self.mode = mode
        self.manualURL = manualURL
    }

    public static var system: ProxyConfig { ProxyConfig(mode: .system) }
    public static func manual(_ url: String) -> ProxyConfig { ProxyConfig(mode: .manual, manualURL: url) }
    public static var direct: ProxyConfig { ProxyConfig(mode: .direct) }

    public var normalizedManualURL: String {
        ProxySupport.normalized(manualURL)
    }

    public func urlSessionConfiguration() -> URLSessionConfiguration {
        switch mode {
        case .system:
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 600
            return config
        case .manual:
            return ProxySupport.urlSessionConfiguration(proxy: normalizedManualURL)
        case .direct:
            let config = URLSessionConfiguration.default
            config.connectionProxyDictionary = [:]
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 600
            return config
        }
    }

    public func ytDlpProxyArguments() -> [String] {
        switch mode {
        case .system:
            return []
        case .manual:
            return ProxySupport.ytDlpProxyArguments(normalizedManualURL)
        case .direct:
            return ["--proxy", ""]
        }
    }

    public func childEnvironment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = ProxySupport.childEnvironment(base: base, proxy: "")
        for key in Self.proxyEnvironmentKeys {
            env.removeValue(forKey: key)
        }
        switch mode {
        case .system:
            break
        case .manual:
            let proxy = normalizedManualURL
            if !proxy.isEmpty {
                env["http_proxy"] = proxy
                env["https_proxy"] = proxy
                env["HTTP_PROXY"] = proxy
                env["HTTPS_PROXY"] = proxy
                env["ALL_PROXY"] = proxy
            }
        case .direct:
            env["NO_PROXY"] = "*"
            env["no_proxy"] = "*"
        }
        return env
    }

    private static let proxyEnvironmentKeys = [
        "http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY",
        "all_proxy", "ALL_PROXY", "no_proxy", "NO_PROXY",
    ]
}
