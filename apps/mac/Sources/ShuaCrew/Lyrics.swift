import AppKit
import ShuaCrewCore
import SwiftUI

/// Lyrics for what's playing, time-synced when there are any: from the song's own lyrics in Music, else LRCLIB
/// (a free lyrics library; only the song's title, artist and length are sent). Cached per song for the session.
@MainActor
final class LyricsStore: ObservableObject {
    static let shared = LyricsStore()
    static var enabled: Bool { UserDefaults.standard.object(forKey: "shua.lyrics") as? Bool ?? true }

    enum State: Equatable { case idle, loading, synced(LRC), plain(String), none }
    @Published private(set) var state: State = .idle
    private var song = ""
    private var cache: [String: State] = [:]

    func load(_ p: NotchModel.Playing) {
        let key = "\(p.title)|\(p.artist)"
        guard key != song else { return }
        song = key
        if let hit = cache[key] { state = hit; return }
        state = .loading
        Task {
            let found = await Self.fetch(title: p.title, artist: p.artist, duration: p.duration, app: p.app)
            cache[key] = found
            if song == key { withAnimation(Theme.spring) { state = found } }
        }
    }

    private static func fetch(title: String, artist: String, duration: Double, app: String) async -> State {
        func get(_ path: String, _ items: [URLQueryItem]) async -> Any? {
            var c = URLComponents(string: "https://lrclib.net/api/\(path)")!
            c.queryItems = items
            var r = URLRequest(url: c.url!, timeoutInterval: 6)
            r.setValue("ShuaCrew (a personal Mac assistant)", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }
        func pick(_ j: [String: Any]?) -> State? {
            if let s = j?["syncedLyrics"] as? String, !s.isEmpty { let l = LRC(s); if !l.lines.isEmpty { return .synced(l) } }
            if let s = j?["plainLyrics"] as? String, !s.isEmpty { return .plain(s) }
            return nil
        }
        var items = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        if let s = pick(await get("get", items) as? [String: Any]) { return s }
        // Titles like "Song (feat. X) [Remastered]" rarely match exactly: search, and prefer a synced result.
        let clean = title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
        let results = await get("search", [URLQueryItem(name: "track_name", value: clean), URLQueryItem(name: "artist_name", value: artist)]) as? [[String: Any]] ?? []
        if let s = results.lazy.compactMap({ pick($0) }).first(where: { if case .synced = $0 { true } else { false } }) ?? results.lazy.compactMap({ pick($0) }).first { return s }
        if app == "Music", let own = await musicLyrics(), !own.isEmpty { return .plain(own) }
        return .none
    }

    private static func musicLyrics() async -> String? {
        await Task.detached {
            var err: NSDictionary?
            return NSAppleScript(source: "tell application \"Music\" to get lyrics of current track")?.executeAndReturnError(&err).stringValue
        }.value
    }
}

/// Lyrics the Apple Music way: big bold lines that glide up as the song plays; the line being sung is bright, the
/// rest soft and slightly blurred. Tap a line to jump there.
struct LyricsView: View {
    var p: NotchModel.Playing
    var seek: (Double) -> Void
    var size: CGFloat = 22
    @ObservedObject private var store = LyricsStore.shared

    var body: some View {
        Group {
            switch store.state {
            case .synced(let lrc): synced(lrc)
            case .plain(let text):
                ScrollView(showsIndicators: false) {
                    Text(text).font(Theme.font(size * 0.72, .semibold)).foregroundStyle(.white.opacity(0.85)).lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 24)
                }
            case .loading, .idle:
                VStack(spacing: 8) { ProgressView().controlSize(.small); Text("Finding the lyrics…").font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.5)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .none:
                Label("No lyrics for this one", systemImage: "quote.bubble").font(Theme.font(12.5, .medium)).foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .onAppear { store.load(p) }
        .onChange(of: p.title) { _, _ in store.load(p) }
    }

    private func synced(_ lrc: LRC) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 8, paused: !p.playing)) { ctx in
            let now = p.elapsed(at: ctx.date) + 0.25 // a hair early, like the real thing
            let current = lrc.index(at: now) ?? -1
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: size * 0.62) {
                        Color.clear.frame(height: 30)
                        ForEach(Array(lrc.lines.enumerated()), id: \.offset) { i, line in
                            let d = abs(i - current)
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(Theme.font(size, .bold))
                                .foregroundStyle(.white.opacity(i == current ? 1 : i < current ? 0.32 : 0.45))
                                .blur(radius: i == current ? 0 : min(CGFloat(d) * 0.7, 2.4))
                                .scaleEffect(i == current ? 1 : 0.96, anchor: .leading)
                                .shadow(color: .white.opacity(i == current ? 0.35 : 0), radius: 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .contentShape(Rectangle())
                                .onTapGesture { seek(line.time) }
                                .id(i)
                        }
                        Color.clear.frame(height: 80)
                    }
                }
                .onChange(of: current) { _, i in
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { proxy.scrollTo(max(i, 0), anchor: UnitPoint(x: 0, y: 0.3)) }
                }
                .onAppear { proxy.scrollTo(max(current, 0), anchor: UnitPoint(x: 0, y: 0.3)) }
                .animation(.easeInOut(duration: 0.35), value: current)
            }
        }
    }
}

/// The Apple Intelligence-style edge glow: soft colours flowing round a shape while Shua listens, thinks or talks.
struct AIGlow<S: Shape>: View {
    var shape: S
    var intensity: CGFloat // 0…1
    var level: CGFloat = 0
    var width: CGFloat = 2

    private static var colors: [Color] {
        [Color(red: 0.36, green: 0.6, blue: 1), Color(red: 0.75, green: 0.45, blue: 1), Color(red: 1, green: 0.45, blue: 0.62),
         Color(red: 1, green: 0.7, blue: 0.35), Color(red: 0.36, green: 0.6, blue: 1)]
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: intensity == 0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let gradient = AngularGradient(colors: Self.colors, center: .center, angle: .degrees(t * 70))
            ZStack {
                shape.stroke(gradient, lineWidth: width + 6 * level).blur(radius: 10 + 8 * level).opacity(0.75)
                shape.stroke(gradient, lineWidth: width + 2 * level).blur(radius: 2.5)
                shape.stroke(gradient, lineWidth: max(1, width * 0.6))
            }
            .opacity(intensity)
        }
        .allowsHitTesting(false)
    }
}
