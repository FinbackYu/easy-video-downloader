import Foundation

public struct AppPaths: Sendable, Equatable {
    public let rootDirectory: URL

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory.standardizedFileURL
    }

    public static func defaultRootDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["EASY_VIDEO_DOWNLOADER_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("EasyVideoDownloader", isDirectory: true)
    }

    public var toolsDirectory: URL {
        rootDirectory.appendingPathComponent("tools", isDirectory: true)
    }

    public var settingsFileURL: URL {
        rootDirectory.appendingPathComponent("settings.json")
    }

    public var preferencesFileURL: URL {
        rootDirectory.appendingPathComponent("gui-settings.json")
    }

    public var managedMetadataURL: URL {
        toolsDirectory.appendingPathComponent("managed-metadata.json")
    }

    public var defaultDownloadDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    public func makePersistentDirectory() throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
    }

    public func makeToolsDirectory() throws {
        try FileManager.default.createDirectory(at: toolsDirectory, withIntermediateDirectories: true)
    }

    public func isAppManagedPath(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        let resolvedRoot = toolsDirectory.resolvingSymlinksInPath().path
        let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return resolvedPath.hasPrefix(resolvedRoot + "/") && resolvedPath != resolvedRoot
    }
}

public enum SystemArchitecture {
    public static var currentMachine: String {
        var uts = utsname()
        uname(&uts)
        let mirror = Mirror(reflecting: uts.machine)
        var bytes: [UInt8] = []
        for child in mirror.children {
            if let byte = child.value as? Int8 { bytes.append(UInt8(bitPattern: byte)) }
            else if let byte = child.value as? UInt8 { bytes.append(byte) }
        }
        if let nul = bytes.firstIndex(of: 0) { bytes = Array(bytes[..<nul]) }
        let name = String(bytes: bytes, encoding: .utf8) ?? ""
        return name.isEmpty ? "arm64" : name
    }

    public static var isARM64: Bool {
        currentMachine == "arm64" || currentMachine == "arm64e"
    }

    public static var denoTargetTriple: String {
        isARM64 ? "aarch64-apple-darwin" : "x86_64-apple-darwin"
    }
}

public enum ProxySupport {
    public static func normalized(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("://") { return trimmed }
        return "http://" + trimmed
    }

    public static func isValid(_ raw: String) -> Bool {
        let normalized = normalized(raw)
        if normalized.isEmpty { return true }
        guard let components = URLComponents(string: normalized),
              let scheme = components.scheme?.lowercased(),
              ["http", "https", "socks5", "socks5h", "socks4"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            return false
        }
        return true
    }

    public static func urlSessionConfiguration(proxy rawProxy: String) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        let normalizedProxy = normalized(rawProxy)
        guard isValid(normalizedProxy), let url = URLComponents(string: normalizedProxy),
              let host = url.host else {
            return config
        }
        let port = NSNumber(value: url.port ?? (url.scheme?.lowercased() == "socks5" ? 1080 : 8080))
        if url.scheme?.lowercased().hasPrefix("socks") == true {
            config.connectionProxyDictionary = [
                "SOCKSEnable": NSNumber(value: 1),
                "SOCKSProxy": host,
                "SOCKSPort": port,
            ]
        } else {
            config.connectionProxyDictionary = [
                "HTTPEnable": NSNumber(value: 1),
                "HTTPProxy": host,
                "HTTPPort": port,
                "HTTPSEnable": NSNumber(value: 1),
                "HTTPSProxy": host,
                "HTTPSPort": port,
            ]
        }
        return config
    }

    public static func childEnvironment(base: [String: String] = ProcessInfo.processInfo.environment, proxy rawProxy: String = "") -> [String: String] {
        var env = base
        let standardDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let existingPath = base["PATH"] ?? ""
        let existingComponents = existingPath.split(separator: ":").map(String.init)
        var combined: [String] = []
        for entry in standardDirs + existingComponents where !combined.contains(entry) {
            combined.append(entry)
        }
        env["PATH"] = combined.joined(separator: ":")

        let proxy = normalized(rawProxy)
        if !proxy.isEmpty {
            env["https_proxy"] = proxy
            env["http_proxy"] = proxy
            env["HTTPS_PROXY"] = proxy
            env["HTTP_PROXY"] = proxy
            env["ALL_PROXY"] = proxy
        }
        return env
    }

    public static func ytDlpProxyArguments(_ rawProxy: String) -> [String] {
        let proxy = normalized(rawProxy)
        return proxy.isEmpty ? [] : ["--proxy", proxy]
    }
}
