import AppKit
import Foundation

public enum ThumbnailLoader {
    public static func loadImage(url: URL?, fallbackURLs: [URL] = [], proxy: String = "") async -> NSImage? {
        var strings: [String] = []
        if let url { strings.append(url.absoluteString) }
        for extra in fallbackURLs where !strings.contains(extra.absoluteString) {
            strings.append(extra.absoluteString)
        }
        return await loadImage(urlStrings: strings, proxy: proxy)
    }

    public static func loadImage(for info: VideoInfo, proxy: String = "") async -> NSImage? {
        await loadImage(urlStrings: FormatLogic.thumbnailCandidateURLs(for: info).map(\.absoluteString), proxy: proxy)
    }

    private static func loadImage(urlStrings: [String], proxy: String) async -> NSImage? {
        let client = NetworkClient(proxyURLString: proxy)
        for string in urlStrings {
            try? Task.checkCancellation()
            guard let url = URL(string: string),
                  let data = try? await client.fetchData(from: url, timeout: 20),
                  let image = NSImage(data: data),
                  image.size.width > 0, image.size.height > 0 else {
                continue
            }
            return image
        }
        return nil
    }
}
