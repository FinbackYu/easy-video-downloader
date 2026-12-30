import Foundation
import XCTest
@testable import EasyVideoDownloaderKit

final class ResilienceAndProxyTests: XCTestCase {
    private func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("EVD Resilience \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func writeScript(_ path: URL, body: String) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: path.path)
    }

    private func fakeYTDlp(version: String) -> String {
        "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then echo \"\(version)\"; exit 0; fi\nexit 0\n"
    }

    private func fakeFFmpeg(withLame: Bool) -> String {
        let lameLine = withLame ? "echo \" A....D libmp3lame           MP3 encoding\"\n" : ""
        return """
        #!/bin/sh
        for a in "$@"; do
          if [ "$a" = "-encoders" ]; then
            echo "Encoders:"
            echo " A....D libx264             H.264 encoding"
            \(lameLine)            exit 0
          fi
        done
        echo "ffmpeg version 8.0-test Copyright"
        exit 0
        """
    }

    private var fakeFFprobe: String {
        "#!/bin/sh\necho \"ffprobe version 8.0-test\"\nexit 0\n"
    }

    func testManualProxyValidationPortsAndSchemes() {
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:0"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:65536"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:99999"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:-1"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:abc"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:8080/proxy"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:8080?x=1"))
        XCTAssertFalse(ProxySupport.isValid("http://bad host:8080"))
        XCTAssertFalse(ProxySupport.isValid("ftp://127.0.0.1:21"))

        XCTAssertTrue(ProxySupport.isValid("http://127.0.0.1:1"))
        XCTAssertTrue(ProxySupport.isValid("http://127.0.0.1:65535"))
        XCTAssertTrue(ProxySupport.isValid("http://127.0.0.1:8080"))
        XCTAssertTrue(ProxySupport.isValid("http://[::1]:7897"))

        for scheme in ["socks5", "socks5h", "socks4"] {
            let raw = "\(scheme)://127.0.0.1"
            XCTAssertTrue(ProxySupport.isValid(raw))
            let dict = ProxySupport.urlSessionConfiguration(proxy: raw).connectionProxyDictionary ?? [:]
            XCTAssertEqual((dict["SOCKSPort"] as? NSNumber)?.intValue, 1080, "scheme \(scheme) default port")
            XCTAssertEqual(dict["SOCKSProxy"] as? String, "127.0.0.1")
        }

        let httpDict = ProxySupport.urlSessionConfiguration(proxy: "http://127.0.0.1").connectionProxyDictionary ?? [:]
        XCTAssertEqual((httpDict["HTTPPort"] as? NSNumber)?.intValue, 8080)

        let socksConfig = ProxyConfig.manual("socks5h://127.0.0.1:1080")
        XCTAssertEqual(socksConfig.ytDlpProxyArguments(), ["--proxy", "socks5h://127.0.0.1:1080"])
        let socksEnv = socksConfig.childEnvironment(base: ["PATH": "/usr/bin", "http_proxy": "http://stale:1"])
        XCTAssertEqual(socksEnv["all_proxy"], "socks5h://127.0.0.1:1080")
        XCTAssertNil(socksEnv["http_proxy"])
        XCTAssertNil(socksEnv["https_proxy"])

        let invalidManual = ProxyConfig.manual("http://127.0.0.1:99999")
        XCTAssertEqual(invalidManual.ytDlpProxyArguments(), [])
    }

    func testSystemProxyFixedHTTPSSplitSOCKSAndExceptions() async throws {
        let fixedSettings: [String: Any] = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 1111,
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 2222,
            "ExceptionsList": ["*.internal", "localhost", "<local>"],
        ]
        let httpsURL = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=1"))
        let httpsRoute = await ProxyConfig.system.resolved(for: httpsURL, systemSettings: fixedSettings)
        XCTAssertEqual(httpsRoute.ytDlpProxyArguments(), ["--proxy", "http://127.0.0.1:2222"])
        XCTAssertEqual(httpsRoute.systemRoute?.httpsProxy, "http://127.0.0.1:2222")
        XCTAssertEqual(httpsRoute.systemRoute?.httpProxy, "http://127.0.0.1:1111")
        XCTAssertEqual(httpsRoute.systemRoute?.noProxy, "*.internal,localhost")
        let env = httpsRoute.childEnvironment(base: ["PATH": "/usr/bin", "HTTP_PROXY": "http://stale:1"])
        XCTAssertEqual(env["https_proxy"], "http://127.0.0.1:2222")
        XCTAssertEqual(env["http_proxy"], "http://127.0.0.1:1111")
        XCTAssertEqual(env["NO_PROXY"], "*.internal,localhost")

        let bypassURL = try XCTUnwrap(URL(string: "https://api.internal/status"))
        let bypassRoute = await ProxyConfig.system.resolved(for: bypassURL, systemSettings: fixedSettings)
        XCTAssertEqual(bypassRoute.ytDlpProxyArguments(), ["--proxy", ""])
        let bypassEnv = bypassRoute.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://stale:1"])
        XCTAssertNil(bypassEnv["https_proxy"])
        XCTAssertNil(bypassEnv["http_proxy"])

        let socksOnly: [String: Any] = [
            "SOCKSEnable": 1, "SOCKSProxy": "127.0.0.1", "SOCKSPort": 1081,
        ]
        let socksURL = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=1"))
        let socksRoute = await ProxyConfig.system.resolved(for: socksURL, systemSettings: socksOnly)
        XCTAssertEqual(socksRoute.ytDlpProxyArguments(), ["--proxy", "socks5://127.0.0.1:1081"])
        let socksEnv = socksRoute.childEnvironment(base: ["PATH": "/usr/bin"])
        XCTAssertEqual(socksEnv["all_proxy"], "socks5://127.0.0.1:1081")
        XCTAssertNil(socksEnv["http_proxy"])
    }

    func testPACScriptResolutionAndFallback() async throws {
        let script = """
        function FindProxyForURL(url, host) {
            if (dnsDomainIs(host, ".video.test")) return "PROXY pac-proxy.local:8080; DIRECT";
            if (shExpMatch(host, "*.sock.test")) return "SOCKS 127.0.0.1:1080";
            return "DIRECT";
        }
        """
        let pacSettings: [String: Any] = [
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://pac.example.test/proxy.pac",
            "HTTPEnable": 1, "HTTPProxy": "10.0.0.1", "HTTPPort": 3128,
            "HTTPSEnable": 1, "HTTPSProxy": "10.0.0.1", "HTTPSPort": 3128,
        ]

        let httpProxyURL = try XCTUnwrap(URL(string: "https://cdn.video.test/master.m3u8"))
        let provider: @Sendable (URL) async throws -> String = { _ in script }
        let resolvedHTTP = await ProxyConfig.system.resolved(for: httpProxyURL, systemSettings: pacSettings, pacScriptProvider: provider)
        XCTAssertEqual(resolvedHTTP.ytDlpProxyArguments(), ["--proxy", "http://pac-proxy.local:8080"])
        XCTAssertEqual(resolvedHTTP.childEnvironment(base: ["PATH": "/usr/bin"])["https_proxy"], "http://pac-proxy.local:8080")

        let socksPACURL = try XCTUnwrap(URL(string: "https://a.sock.test/x"))
        let resolvedSOCKS = await ProxyConfig.system.resolved(for: socksPACURL, systemSettings: pacSettings, pacScriptProvider: provider)
        XCTAssertEqual(resolvedSOCKS.ytDlpProxyArguments(), ["--proxy", "socks5://127.0.0.1:1080"])

        let directPACURL = try XCTUnwrap(URL(string: "https://www.apple.com/"))
        let resolvedDirect = await ProxyConfig.system.resolved(for: directPACURL, systemSettings: pacSettings, pacScriptProvider: provider)
        XCTAssertEqual(resolvedDirect.ytDlpProxyArguments(), ["--proxy", ""])
        XCTAssertNil(resolvedDirect.childEnvironment(base: ["PATH": "/usr/bin"])["https_proxy"])

        let failingProvider: @Sendable (URL) async throws -> String = { _ in throw URLError(.cannotFindHost) }
        let fallback = await ProxyConfig.system.resolved(for: httpProxyURL, systemSettings: pacSettings, pacScriptProvider: failingProvider)
        XCTAssertEqual(fallback.ytDlpProxyArguments(), ["--proxy", "http://10.0.0.1:3128"])

        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pacFile = root.appendingPathComponent("proxy.pac")
        try script.write(to: pacFile, atomically: true, encoding: .utf8)
        var filePACSettings = pacSettings
        filePACSettings["ProxyAutoConfigURLString"] = pacFile.absoluteString
        let fromFile = await ProxyConfig.system.resolved(for: httpProxyURL, systemSettings: filePACSettings)
        XCTAssertEqual(fromFile.ytDlpProxyArguments(), ["--proxy", "http://pac-proxy.local:8080"])
    }

    func testServicesPassResolvedSystemProxyToArgsAndEnvironment() async throws {
        let route = SystemProxyRoute(
            ytDlpProxy: "http://127.0.0.1:9123",
            httpProxy: "http://127.0.0.1:9123",
            httpsProxy: "http://127.0.0.1:9123"
        )
        let proxy = ProxyConfig(mode: .system, systemRoute: route)

        let videoJSON = #"{"title":"T","_type":"video","duration":5,"formats":[{"format_id":"18","vcodec":"avc1","acodec":"mp4a","height":360}]}"#
        let captured = ArgAndEnvCapture()
        let service = YtDlpService(runner: { args, cfgProxy, _ in
            captured.record(args: args, env: cfgProxy.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://stale:1"]))
            return ProcessResult(exitCode: 0, stdout: videoJSON, stderr: "")
        })
        let cfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: "/tmp", proxy: proxy)
        _ = try await service.fetchVideoInfo(urlString: "https://www.youtube.com/watch?v=abc", configuration: cfg)
        let metaCall = try XCTUnwrap(captured.calls.first)
        assertHasProxyArgument(metaCall.args, expected: "http://127.0.0.1:9123")
        XCTAssertEqual(metaCall.env["https_proxy"], "http://127.0.0.1:9123")

        let downloadCapture = ArgAndEnvCapture()
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outputFile = root.appendingPathComponent("out.mp4")
        let downloader = DownloadService(runner: { _, args, cfgProxy, _, onLine in
            downloadCapture.record(args: args, env: cfgProxy.childEnvironment(base: ["PATH": "/usr/bin", "http_proxy": "http://stale:1"]))
            try? Data("ok".utf8).write(to: outputFile)
            await onLine("EVDFILE|\(outputFile.path)")
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        })
        let dcfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: root.path, proxy: proxy)
        _ = try await downloader.download(configuration: dcfg, url: "https://www.youtube.com/watch?v=abc", selector: "best", extraArgs: [], allParts: false, session: DownloadSession()) { _ in }
        let dlCall = try XCTUnwrap(downloadCapture.calls.first)
        assertHasProxyArgument(dlCall.args, expected: "http://127.0.0.1:9123")
        XCTAssertEqual(dlCall.env["https_proxy"], "http://127.0.0.1:9123")
        XCTAssertEqual(dlCall.env["http_proxy"], "http://127.0.0.1:9123")
    }

    private func assertHasProxyArgument(_ args: [String], expected: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let idx = args.firstIndex(of: "--proxy"), idx + 1 < args.count else {
            return XCTFail("Missing --proxy in \(args)", file: file, line: line)
        }
        XCTAssertEqual(args[idx + 1], expected, file: file, line: line)
    }

    func testFFmpegPairDetectionRequiresColocatedProbeAndLame() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root.appendingPathComponent("appdata", isDirectory: true))
        let manager = ToolManager(paths: paths)

        let goodDir = root.appendingPathComponent("good-bin", isDirectory: true)
        try writeScript(goodDir.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: true))
        try writeScript(goodDir.appendingPathComponent("ffprobe"), body: fakeFFprobe)

        let goodSnapshot = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: goodDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: goodDir.appendingPathComponent("ffprobe").path
        ))
        XCTAssertFalse(goodSnapshot.missingTools.contains(.ffmpeg))
        XCTAssertEqual(canonical(goodSnapshot.ffmpegPath), canonical(goodDir.appendingPathComponent("ffmpeg").path))
        XCTAssertEqual(canonical(goodSnapshot.ffprobePath), canonical(goodDir.appendingPathComponent("ffprobe").path))
        XCTAssertEqual(goodSnapshot.item(for: .ffmpeg)?.isAppManaged, false)
        let cfg = goodSnapshot.configuration(downloadDirectory: root.path)
        XCTAssertEqual(canonical(cfg.ffmpegDirectory), canonical(goodDir.path))

        let noProbeDir = root.appendingPathComponent("no-probe-bin", isDirectory: true)
        try writeScript(noProbeDir.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: true))
        let otherProbeDir = root.appendingPathComponent("other-probe-bin", isDirectory: true)
        try writeScript(otherProbeDir.appendingPathComponent("ffprobe"), body: fakeFFprobe)

        let splitSnapshot = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: noProbeDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: otherProbeDir.appendingPathComponent("ffprobe").path
        ))
        if !splitSnapshot.ffmpegPath.isEmpty {
            XCTAssertNotEqual(canonical(splitSnapshot.ffmpegPath), canonical(noProbeDir.appendingPathComponent("ffmpeg").path), "ffmpeg without co-located ffprobe must not be paired with a remote ffprobe")
            XCTAssertEqual(canonical(URL(fileURLWithPath: splitSnapshot.ffprobePath).deletingLastPathComponent().path),
                           canonical(URL(fileURLWithPath: splitSnapshot.ffmpegPath).deletingLastPathComponent().path))
        } else {
            XCTAssertTrue(splitSnapshot.missingTools.contains(.ffmpeg))
        }

        let noLameDir = root.appendingPathComponent("no-lame-bin", isDirectory: true)
        try writeScript(noLameDir.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: false))
        try writeScript(noLameDir.appendingPathComponent("ffprobe"), body: fakeFFprobe)
        let noLameSnapshot = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: noLameDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: noLameDir.appendingPathComponent("ffprobe").path
        ))
        XCTAssertNotEqual(canonical(noLameSnapshot.ffmpegPath), canonical(noLameDir.appendingPathComponent("ffmpeg").path), "FFmpeg lacking libmp3lame must not be accepted as ready")

        try FileManager.default.createDirectory(at: paths.toolsDirectory, withIntermediateDirectories: true)
        try writeScript(paths.toolsDirectory.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: true))
        try writeScript(paths.toolsDirectory.appendingPathComponent("ffprobe"), body: fakeFFprobe)
        let fallbackManaged = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: noLameDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: noLameDir.appendingPathComponent("ffprobe").path
        ))
        XCTAssertTrue(fallbackManaged.ffmpegPath.contains(paths.toolsDirectory.path))
        XCTAssertTrue(fallbackManaged.item(for: .ffmpeg)?.isAppManaged == true)
        XCTAssertFalse(fallbackManaged.missingTools.contains(.ffmpeg))
    }

    func testAtomicReplacementProtectsTargetAndRecoversFromCrash() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        try paths.makeToolsDirectory()
        let manager = ToolManager(paths: paths)
        let target = paths.toolsDirectory.appendingPathComponent("yt-dlp")

        let v1 = root.appendingPathComponent("yt-v1")
        try writeScript(v1, body: fakeYTDlp(version: "2025.01.01"))
        try await manager.replaceSingleBinary(from: v1, to: target, kind: .ytDlp, proxy: .direct)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), fakeYTDlp(version: "2025.01.01"))

        let broken = root.appendingPathComponent("yt-broken")
        try writeScript(broken, body: "#!/bin/sh\nexit 1\n")
        do {
            try await manager.replaceSingleBinary(from: broken, to: target, kind: .ytDlp, proxy: .direct)
            XCTFail("Broken staged binary must fail verification")
        } catch is ToolError {
            // Expected: target untouched.
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), fakeYTDlp(version: "2025.01.01"))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        let v2 = root.appendingPathComponent("yt-v2")
        try writeScript(v2, body: fakeYTDlp(version: "2026.02.02"))
        try await manager.replaceSingleBinary(from: v2, to: target, kind: .ytDlp, proxy: .direct)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), fakeYTDlp(version: "2026.02.02"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: target.path))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        let ffmpegTarget = paths.toolsDirectory.appendingPathComponent("ffmpeg")
        let probeTarget = paths.toolsDirectory.appendingPathComponent("ffprobe")
        try writeScript(ffmpegTarget, body: fakeFFmpeg(withLame: true))
        try writeScript(probeTarget, body: fakeFFprobe)
        let badFF = root.appendingPathComponent("ffmpeg-bad")
        try writeScript(badFF, body: fakeFFmpeg(withLame: false))
        let newProbe = root.appendingPathComponent("ffprobe-new")
        try writeScript(newProbe, body: fakeFFprobe)

        do {
            try await manager.replaceFFmpegPair(stagedFFmpeg: badFF, stagedFFprobe: newProbe, proxy: .direct)
            XCTFail("Incomplete FFmpeg pair must fail verification")
        } catch is ToolError {
            // Expected: old pair untouched.
        }
        XCTAssertEqual(try String(contentsOf: ffmpegTarget, encoding: .utf8), fakeFFmpeg(withLame: true))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        let movedTarget = paths.toolsDirectory.appendingPathComponent("deno")
        try writeScript(movedTarget, body: "#!/bin/sh\necho deno 2.8.0\n")
        let movedBackup = movedTarget.appendingPathExtension("old")
        try FileManager.default.moveItem(at: movedTarget, to: movedBackup)

        try writeScript(ffmpegTarget, body: fakeFFmpeg(withLame: true))
        let ffBackup = ffmpegTarget.appendingPathExtension("old")
        try FileManager.default.moveItem(at: ffmpegTarget, to: ffBackup)

        let staleBackup = target.appendingPathExtension("old")
        try writeScript(staleBackup, body: fakeYTDlp(version: "2000.01.01"))

        let oldStaging = paths.toolsDirectory.appendingPathComponent(".yt-dlp.staging-old")
        try writeScript(oldStaging, body: "old")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: oldStaging.path)
        let recentStaging = paths.toolsDirectory.appendingPathComponent(".yt-dlp.staging-recent")
        try writeScript(recentStaging, body: "recent")

        let recoveredSnapshot = await manager.detectTools(savedSettings: AppSettings(ytDlpPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedTarget.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedBackup.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ffmpegTarget.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ffBackup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleBackup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldStaging.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentStaging.path))
        XCTAssertEqual(recoveredSnapshot.ytDlpPath, target.standardizedFileURL.path, "detectTools should find restored yt-dlp: \(recoveredSnapshot)")
    }

    private func assertCleanToolsDirectory(_ dir: URL) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let leftovers = names.filter { $0.contains(".staging-") || $0.hasSuffix(".old") }
        XCTAssertTrue(leftovers.isEmpty, "Unexpected leftover files in tools dir: \(leftovers)")
    }
}

private final class ArgAndEnvCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(args: [String], env: [String: String])] = []

    var calls: [(args: [String], env: [String: String])] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func record(args: [String], env: [String: String]) {
        lock.lock()
        storage.append((args, env))
        lock.unlock()
    }
}
