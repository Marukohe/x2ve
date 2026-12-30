import ImageIO
import SwiftUI
import UIKit

actor ImageLoader {
    static let shared = ImageLoader()
    // Only read synchronously outside the actor; NSCache itself is thread-safe.
    nonisolated(unsafe) private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 120 << 20
        return cache
    }()
    /// Apart from content images, so that a few large ones do not push out every avatar.
    nonisolated(unsafe) private static let small: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 40 << 20
        return cache
    }()
    private static func cache(_ pixels: Int) -> NSCache<NSString, UIImage> { pixels == avatarPixels ? small : memory }
    private var running: [String: Task<UIImage, Error>] = [:]
    // Avatars get their own connection and disk cache so they do not compete with large content images.
    private let avatars = ImageLoader.session("avatars", disk: 60 << 20, timeout: 10)
    private let content = ImageLoader.session("images", disk: 300 << 20, timeout: 30)
    static let avatarPixels = 144

    private static func session(_ name: String, disk: Int, timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.default
        let folder = URL.cachesDirectory.appending(path: name, directoryHint: .isDirectory)
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: disk, directory: folder)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = timeout
        return URLSession(configuration: config)
    }

    private static func key(_ url: URL, _ pixels: Int) -> String { "\(pixels)|\(url.absoluteString)" }

    nonisolated static func ready(_ url: URL, pixels: Int) -> UIImage? {
        cache(pixels).object(forKey: key(url, pixels) as NSString)
    }

    func image(_ url: URL, pixels: Int) async throws -> UIImage {
        let key = Self.key(url, pixels)
        if let hit = Self.cache(pixels).object(forKey: key as NSString) { return hit }
        if let task = running[key] { return try await task.value }
        let isAvatar = pixels == Self.avatarPixels
        let session = isAvatar ? avatars : content
        let task = Task.detached(priority: .userInitiated) {
            // Avatars have no retry button, so retry twice on failure.
            var waits: [Duration] = isAvatar ? [.milliseconds(400), .seconds(2)] : []
            while true {
                do { return try await Self.fetch(url, pixels: pixels, session: session) }
                catch {
                    guard !waits.isEmpty else { throw error }
                    try await Task.sleep(for: waits.removeFirst())
                }
            }
        }
        running[key] = task
        defer { running[key] = nil }
        let image = try await task.value
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        Self.cache(pixels).setObject(image, forKey: key as NSString, cost: cost)
        return image
    }

    /// Connect to the avatar server while the list loads, saving the handshake once the list arrives.
    nonisolated func connect() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["X2VE_HOST"] != nil { return }  // Tests stay away from the real site
        #endif
        var request = URLRequest(url: URL(string: "https://cdn.v2ex.com/")!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        avatars.dataTask(with: request).resume()
    }

    /// Fetch all avatars of a page as soon as the list arrives, without waiting for rows to scroll in.
    nonisolated func prefetch(_ urls: [URL?]) {
        // Request in list order so visible ones arrive first; image() merges duplicates.
        for url in urls.compactMap({ $0 }) where Self.ready(url, pixels: Self.avatarPixels) == nil {
            Task { _ = try? await image(url, pixels: Self.avatarPixels) }
        }
    }

    private static func fetch(_ url: URL, pixels: Int, session: URLSession) async throws -> UIImage {
        let request = URLRequest(url: url, cachePolicy: session.configuration.requestCachePolicy,
                                 timeoutInterval: session.configuration.timeoutIntervalForRequest)
        let (data, response) = try await session.data(for: request)
        do {
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
            return try decode(data, pixels: pixels)
        } catch {
            // Do not keep a bad response in the cache, or retries would get it again.
            session.configuration.urlCache?.removeCachedResponse(for: request)
            throw error
        }
    }

    private static func decode(_ data: Data, pixels: Int) throws -> UIImage {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw URLError(.cannotDecodeContentData)
        }
        return pixels == avatarPixels ? rounded(image) : UIImage(cgImage: image)
    }
}

extension ImageLoader {
    /// Cuts the avatar to a square with round corners once, so that no frame has to clip it again while scrolling.
    private static func rounded(_ image: CGImage) -> UIImage {
        let side = CGFloat(avatarPixels), area = CGRect(x: 0, y: 0, width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: area.size, format: format).image { context in
            context.cgContext.addPath(RoundedRectangle(cornerRadius: side * Avatar.corner, style: .continuous).path(in: area).cgPath)
            context.cgContext.clip()
            let scale = max(side / CGFloat(image.width), side / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            UIImage(cgImage: image).draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }
}

struct Avatar: View {
    nonisolated static let corner: CGFloat = 0.26  // Of the side
    let url: URL?
    let size: CGFloat
    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * Self.corner, style: .continuous).fill(Color.subtle)
            if let image { Image(uiImage: image).resizable() }
            else if let url {
                // Only an avatar that is not in memory needs a task and a second update.
                Color.clear.task(id: url) {
                    if let image = try? await ImageLoader.shared.image(url, pixels: ImageLoader.avatarPixels) { loaded = (url, image) }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension Avatar {
    private var image: UIImage? {
        guard let url else { return nil }
        return loaded?.url == url ? loaded?.image : ImageLoader.ready(url, pixels: ImageLoader.avatarPixels)
    }
}

struct ContentImage: View {
    let url: String
    let link: String?
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    @Environment(\.showImage) private var showImage
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let image = image ?? URL(string: url).flatMap({ ImageLoader.ready($0, pixels: 1600) }) {
                Button {
                    // Follow the link if it points to another page; otherwise show the full image.
                    if let link, let target = URL(string: link), !link.contains("imgur.com") { openURL(target) }
                    else if let target = URL(string: url) { showImage(target) }
                } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, 460), alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: image.size.width > 80 ? 12 : 0, style: .continuous))
                }
                .buttonStyle(.plain).accessibilityLabel(tr("Image"))
            } else {
                Button { failed = false; attempt += 1 } label: {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.subtle)
                        .frame(height: failed ? 64 : 200)
                        .overlay {
                            if failed { Text(tr("Image failed to load. Tap to retry.")).font(.app(13)).foregroundStyle(Color.soft) }
                        }
                }
                .buttonStyle(.plain).disabled(!failed)
            }
        }
        .task(id: attempt) {
            guard let target = URL(string: url) else { failed = true; return }
            do { image = try await ImageLoader.shared.image(target, pixels: 1600) }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct ImageViewer: View {
    let url: URL
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image { ZoomView(image: image).ignoresSafeArea() }
            else if failed { Text(tr("Image failed to load")).foregroundStyle(.white.opacity(0.7)) }
            else { ProgressView().tint(.white) }
        }
        .overlay(alignment: .top) {
            HStack {
                RoundButton(icon: "xmark", label: tr("Close")) { dismiss() }
                Spacer()
                if let image {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(tr("Image"))) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color.ink).frame(width: 44, height: 44).glassCircle()
                    }
                    .accessibilityLabel(tr("Share image"))
                }
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .environment(\.colorScheme, .dark)
        .task {
            do { image = try await ImageLoader.shared.image(url, pixels: 4096) } catch { failed = true }
        }
    }
}

private struct ZoomView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView(image: image) }
    func updateUIView(_ view: ZoomScrollView, context: Context) {}

    final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
        private let imageView: UIImageView
        private var fitted: CGSize = .zero

        init(image: UIImage) {
            imageView = UIImageView(image: image)
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 5
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            addSubview(imageView)
            let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)
        }
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let size = imageView.image?.size, bounds.width > 0 else { return }
            if fitted != bounds.size {
                fitted = bounds.size
                zoomScale = 1
                // Fit tall images to the width; show everything else whole.
                let byWidth = bounds.width / size.width
                let scale = size.height > size.width * 2.5 ? byWidth : min(byWidth, bounds.height / size.height)
                imageView.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
                contentSize = imageView.frame.size
            }
            contentInset = UIEdgeInsets(top: max(0, (bounds.height - contentSize.height) / 2),
                                        left: max(0, (bounds.width - contentSize.width) / 2), bottom: 0, right: 0)
        }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
            if zoomScale > 1 { return setZoomScale(1, animated: true) }
            let point = gesture.location(in: imageView)
            let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
