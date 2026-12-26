import SwiftUI
import UIKit

/// Loads and caches images that sit behind the server's authentication.
nonisolated final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    private let cache = NSCache<NSString, UIImage>()
    private let limiter = Limiter(8)

    private init() { cache.totalCostLimit = 120 << 20 }

    private func key(_ client: APIClient, _ path: String, _ size: CGFloat) -> NSString {
        "\(client.profile.id)|\(path)|\(Int(size))" as NSString
    }

    static func identity(_ path: String, _ query: [String: String?]) -> String {
        path + query.keys.sorted().map { "|\($0)=\(query[$0]?.flatMap(\.self) ?? "")" }.joined()
    }

    func cached(_ client: APIClient, _ path: String, maxPixels: CGFloat) -> UIImage? {
        cache.object(forKey: key(client, path, maxPixels))
    }

    func image(_ client: APIClient, _ path: String, query: [String: String?] = [:], maxPixels: CGFloat, cache useCache: Bool = true) async throws -> UIImage {
        let id = key(client, Self.identity(path, query), maxPixels)
        if useCache, let hit = cache.object(forKey: id) { return hit }
        let data = try await limiter.run { try await client.data(path, query) }
        guard let image = Self.decode(data, maxPixels: maxPixels) else { throw APIError.unexpected(String(localized: "The image couldn't be read.")) }
        if useCache { cache.setObject(image, forKey: id, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }

    static func decode(_ data: Data, maxPixels: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    func clear() { cache.removeAllObjects() }
}

private actor Limiter {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(_ count: Int) { free = count }

    func run<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        defer { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
        try Task.checkCancellation()
        return try await work()
    }
}

/// An image from the server, filling whatever frame it is given.
struct RemoteImage: View {
    let path: String
    var query: [String: String?] = [:]
    var maxPixels: CGFloat = 640
    var contentMode: ContentMode = .fill
    var placeholder = "photo"

    @Environment(ServerSession.self) private var session
    @State private var image: UIImage?
    @State private var failed = false

    private var identity: String { ImageLoader.identity(path, query) }

    var body: some View {
        Rectangle()
            .fill(Color.tile)
            .overlay {
                if let image = image ?? ImageLoader.shared.cached(session.client, identity, maxPixels: maxPixels) {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                } else if failed {
                    Image(systemName: placeholder).foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: identity) {
                failed = false
                do {
                    image = try await ImageLoader.shared.image(session.client, path, query: query, maxPixels: maxPixels)
                } catch is CancellationError {} catch { failed = true }
            }
    }
}
