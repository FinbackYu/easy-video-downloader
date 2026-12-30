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
    public var systemRoute: SystemProxyRoute?

    public init(mode: ProxyMode = .system, manualURL: String = "", systemRoute: SystemProxyRoute? = nil) {
        self.mode = mode
        self.manualURL = manualURL
        self.systemRoute = systemRoute
    }

    public static var system: ProxyConfig { ProxyConfig(mode: .system) }
    public static func manual(_ url: String) -> ProxyConfig { ProxyConfig(mode: .manual, manualURL: url) }
    public static var direct: ProxyConfig { ProxyConfig(mode: .direct) }

    public var normalizedManualURL: String {
        ProxySupport.normalized(manualURL)
    }

    public func resolved(
        for targetURL: URL?,
        systemSettings: [String: Any]? = nil,
        pacScriptProvider: (@Sendable (URL) async throws -> String)? = nil
    ) async -> ProxyConfig {
        guard mode == .system, systemRoute == nil else { return self }
        let route = await SystemProxyResolver.resolve(for: targetURL, settings: systemSettings, pacScriptProvider: pacScriptProvider)
        return ProxyConfig(mode: mode, manualURL: manualURL, systemRoute: route)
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
            let route = systemRoute ?? SystemProxyResolver.fixedRoute(for: nil, settings: nil)
            return ["--proxy", route.ytDlpProxy]
        case .manual:
            let proxy = normalizedManualURL
            return ProxySupport.isValid(proxy) && !proxy.isEmpty ? ["--proxy", proxy] : []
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
            let route = systemRoute ?? SystemProxyResolver.fixedRoute(for: nil, settings: nil)
            if !route.httpProxy.isEmpty {
                env["http_proxy"] = route.httpProxy
                env["HTTP_PROXY"] = route.httpProxy
            }
            if !route.httpsProxy.isEmpty {
                env["https_proxy"] = route.httpsProxy
                env["HTTPS_PROXY"] = route.httpsProxy
            }
            if !route.allProxy.isEmpty {
                env["all_proxy"] = route.allProxy
                env["ALL_PROXY"] = route.allProxy
            }
            if !route.noProxy.isEmpty {
                env["no_proxy"] = route.noProxy
                env["NO_PROXY"] = route.noProxy
            }
        case .manual:
            let proxy = normalizedManualURL
            if !proxy.isEmpty, ProxySupport.isValid(proxy), let scheme = URLComponents(string: proxy)?.scheme?.lowercased() {
                if scheme.hasPrefix("socks") {
                    env["all_proxy"] = proxy
                    env["ALL_PROXY"] = proxy
                } else {
                    env["http_proxy"] = proxy
                    env["https_proxy"] = proxy
                    env["HTTP_PROXY"] = proxy
                    env["HTTPS_PROXY"] = proxy
                    env["ALL_PROXY"] = proxy
                }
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
