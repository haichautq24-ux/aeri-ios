import Foundation
import UIKit

/// Lock-free synchronous-read decoded image cache backed by `NSCache` so `LazyVStack` / `LazyHStack`
/// scrolling at 120fps renders thumbnails on frame 0 with zero placeholder flicker and zero main-thread JPEG decode.
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 260
        c.totalCostLimit = 90 * 1024 * 1024 // ~90 MB decoded bitmap cap, auto-evicted under memory pressure
        return c
    }()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 150 * 1024 * 1024,
            diskPath: "vybe_artwork_cache"
        )
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: cfg)
    }()

    private let lock = NSLock()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func store(_ image: UIImage, for url: URL) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: url as NSURL, cost: max(cost, 1))
    }

    func loadImage(from url: URL) async -> UIImage? {
        if let existing = cachedImage(for: url) {
            return existing
        }

        let task: Task<UIImage?, Never>
        lock.lock()
        if let active = inFlight[url] {
            task = active
            lock.unlock()
        } else {
            let newTask = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
                guard let self else { return nil }
                defer {
                    self.lock.lock()
                    self.inFlight.removeValue(forKey: url)
                    self.lock.unlock()
                }
                guard let (data, response) = try? await self.session.data(from: url) else {
                    return nil
                }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }
                guard let raw = UIImage(data: data) else { return nil }
                // Pre-decode image bitmap off the main thread so 120fps scrolling never hitches
                let decoded = await raw.byPreparingForDisplay() ?? raw
                self.store(decoded, for: url)
                return decoded
            }
            inFlight[url] = newTask
            task = newTask
            lock.unlock()
        }
        return await task.value
    }
}
