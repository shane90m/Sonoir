import AppKit
import Combine

/// Fetches Spotify cover thumbnails off the main thread and keeps them cached.
/// Nothing here touches the audio path.
final class ArtworkLoader: ObservableObject {
    @Published var image: NSImage?

    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 100
        return cache
    }()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 30 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad   // a cover's address never changes content
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private var wanted: URL?
    private var task: URLSessionDataTask?

    func load(_ url: URL?) {
        if url == wanted && (image != nil || url == nil) { return }
        wanted = url
        task?.cancel()
        guard let url else {
            image = nil
            return
        }
        if let cached = Self.cache.object(forKey: url as NSURL) {
            image = cached
            return
        }
        image = nil       // never leave the last track's cover up
        task = Self.session.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let loaded = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                Self.cache.setObject(loaded, forKey: url as NSURL)
                guard let self, self.wanted == url else { return }
                self.image = loaded
            }
        }
        task?.resume()
    }
}
