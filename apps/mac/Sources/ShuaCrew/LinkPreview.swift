import AppKit
import ShuaCrewCore
import SwiftUI

/// Real pictures on Shua's cards. A row that links to a page shows that page's own preview picture (the one it
/// offers for link previews), fetched by this Mac from the page Shua cited; Shua can also name a picture directly.
/// Public https only, small and capped, kept in memory for the session, nothing written to disk, no cookies.
/// Off with `shua.cardPictures` (Settings → General).
@MainActor
final class LinkPreview {
    static let shared = LinkPreview()
    static let key = "shua.cardPictures"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private let cache = NSCache<NSString, NSImage>()
    private var missed = Set<String>()
    private var loading: [String: Task<NSImage?, Never>] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.timeoutIntervalForResource = 10
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                                   "Accept-Language": "en"]
        return URLSession(configuration: c)
    }()

    private init() { cache.countLimit = 120 }

    /// What's already in hand, without waiting.
    func cached(page: String?, image: String?) -> NSImage? { cache.object(forKey: (image ?? page ?? "") as NSString) }

    /// The picture for a card row: the one Shua named, else the linked page's own preview picture.
    func image(page: String?, image: String?) async -> NSImage? {
        guard Self.enabled, let key = image ?? page, !key.isEmpty else { return nil }
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if missed.contains(key) { return nil }
        if let running = loading[key] { return await running.value }
        let session = self.session
        let task = Task<NSImage?, Never> {
            if let image, let url = URL(string: image), let got = await Self.picture(url, session) { return got }
            guard let page, let url = URL(string: page), let found = await Self.previewURL(of: url, session) else { return nil }
            return await Self.picture(found, session)
        }
        loading[key] = task
        let result = await task.value
        loading[key] = nil
        if let result { cache.setObject(result, forKey: key as NSString) } else { missed.insert(key) }
        return result
    }

    /// Reads only the top of the page (its head), never the whole thing.
    private nonisolated static func previewURL(of page: URL, _ session: URLSession) async -> URL? {
        guard LinkMeta.isPublicWeb(page) else { return nil }
        do {
            let (bytes, response) = try await session.bytes(from: page)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let final = http.url, LinkMeta.isPublicWeb(final),
                  (http.value(forHTTPHeaderField: "Content-Type") ?? "text/html").lowercased().contains("html") else { return nil }
            var data = Data()
            data.reserveCapacity(64_000)
            for try await b in bytes {
                data.append(b)
                if data.count >= 400_000 { break }
                if b == UInt8(ascii: ">"), data.count > 7, data.suffix(7).elementsEqual("</head>".utf8) { break }
            }
            let html = String(decoding: data, as: UTF8.self)
            return LinkMeta.imageURL(inHTML: html, base: final)
        } catch { return nil }
    }

    /// Downloads a picture (6 MB at most) and keeps a small copy of it.
    private nonisolated static func picture(_ url: URL, _ session: URLSession) async -> NSImage? {
        guard LinkMeta.isPublicWeb(url) else { return nil }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let final = http.url, LinkMeta.isPublicWeb(final),
                  http.expectedContentLength <= 6_000_000 else { return nil }
            var data = Data()
            for try await b in bytes { data.append(b); if data.count > 6_000_000 { return nil } }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640,
                                                                            kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
                  cg.width >= 48, cg.height >= 48 else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        } catch { return nil }
    }
}

/// A picture on a card: a pane of glass with light moving through it while it loads, then the picture comes into
/// focus. If there's no picture to be had, `fallback` stays.
struct LinkPicture<Fallback: View>: View {
    var page: String?
    var image: String?
    var radius: CGFloat = 10
    @ViewBuilder var fallback: Fallback
    @State private var picture: NSImage?
    @State private var settled = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            Color.clear.glass(radius, level: .inset)
            if let picture {
                Color.clear.overlay(Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)).clipShape(shape)
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            } else if settled {
                fallback.transition(.opacity)
            } else {
                shape.fill(Color.white.opacity(0.05)).shimmer()
            }
        }
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.6))
        .clipShape(shape)
        .task(id: (image ?? "") + "|" + (page ?? "")) {
            if let hit = LinkPreview.shared.cached(page: page, image: image) { picture = hit; settled = true; return }
            let got = await LinkPreview.shared.image(page: page, image: image)
            withAnimation(Theme.liquid) { picture = got; settled = true }
        }
    }
}
