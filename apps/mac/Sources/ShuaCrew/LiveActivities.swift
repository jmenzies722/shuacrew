import AppKit
import SwiftUI

/// Live Activities in the notch's ears: something with a live state that you'd otherwise keep checking — a download,
/// a flight, a delivery, a match. Resting, the newest one sits in the ears (its symbol with a progress ring on the
/// left, a few characters of status on the right); peeking or open, each gets a row.
///
/// Downloads are watched here on the Mac (Safari, Chrome, Firefox and Arc partial files in ~/Downloads). Everything
/// else comes from the brain's `live` tool: Shua looks the thing up and starts, updates or ends the activity.
struct LiveActivity: Identifiable, Equatable {
    var id: String
    var symbol: String
    var title: String
    var detail: String
    /// What fits in the right ear (about 6 characters): "62%", "2–1", "12m".
    var short: String
    /// 0...1 when it has a known end.
    var progress: Double?
    var tint: Color = .blue
    var finished = false
    var updated = Date()
    /// Tapping the row asks Shua this.
    var ask: String? = nil
    /// The file this is about (a download): tapping opens it once it's there, the folder button shows it in Finder.
    var path: String? = nil
}

@MainActor
final class LiveDownloads {
    static let shared = LiveDownloads()
    var onChange: (LiveActivity) -> Void = { _ in }
    var onEnd: (String) -> Void = { _ in }
    private let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
    private var known: [String: (size: Int64, at: Date)] = [:]
    private var timer: Timer?

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "shua.liveDownloads") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.liveDownloads") }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.scan() } }
    }

    private func scan() {
        guard Self.enabled else { return }
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var seen = Set<String>()
        for name in names {
            let lower = name.lowercased()
            guard lower.hasSuffix(".download") || lower.hasSuffix(".crdownload") || lower.hasSuffix(".part") else { continue }
            let url = folder.appendingPathComponent(name)
            seen.insert(name)
            var done: Int64 = 0, total: Int64 = 0
            var final = (name as NSString).deletingPathExtension
            if lower.hasSuffix(".download") {
                // Safari: a bundle with the partial file and an Info.plist that knows the total.
                if let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) {
                    done = (info["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value ?? 0
                    total = (info["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value ?? 0
                }
                if done == 0 { done = Self.size(url) }
            } else {
                done = Self.size(url)
                if final.hasPrefix("Unconfirmed ") { final = "Download" }
            }
            let previous = known[name]
            let speed = previous.map { Double(done - $0.size) / max(0.5, Date().timeIntervalSince($0.at)) } ?? 0
            known[name] = (done, Date())
            let progress = total > 0 ? min(1, Double(done) / Double(total)) : nil
            var detail = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
            if total > 0 { detail += " of " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file) }
            if speed > 0 {
                detail += " · " + ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s"
                if total > done { detail += " · " + Self.eta(Double(total - done) / speed) + " left" }
            }
            let short = progress.map { "\(Int($0 * 100))%" } ?? ByteCountFormatter.string(fromByteCount: done, countStyle: .file).replacingOccurrences(of: " ", with: "")
            onChange(LiveActivity(id: "download:" + name, symbol: "arrow.down.circle.fill", title: final, detail: detail, short: short, progress: progress, tint: .blue, path: url.path))
        }
        for gone in Set(known.keys).subtracting(seen) {
            known[gone] = nil
            let final = (gone as NSString).deletingPathExtension
            if fm.fileExists(atPath: folder.appendingPathComponent(final).path) {
                onChange(LiveActivity(id: "download:" + gone, symbol: "checkmark.circle.fill", title: final, detail: "Downloaded · tap to open", short: "Done", progress: 1, tint: .green, finished: true, path: folder.appendingPathComponent(final).path))
            } else {
                onEnd("download:" + gone) // cancelled
            }
        }
    }

    private static func size(_ url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        var sum: Int64 = 0
        while let f = items?.nextObject() as? URL { sum += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return sum
    }

    private static func eta(_ s: Double) -> String {
        s < 60 ? "\(max(1, Int(s)))s" : s < 3600 ? "\(Int(s / 60))m" : "\(Int(s / 3600))h \(Int(s.truncatingRemainder(dividingBy: 3600) / 60))m"
    }
}

/// Left ear: the activity's symbol inside its progress ring.
struct ActivityGlyph: View {
    var a: LiveActivity
    var size: CGFloat = 18
    var body: some View {
        ZStack {
            if let p = a.progress, !a.finished {
                Circle().stroke(a.tint.opacity(0.22), lineWidth: 2)
                Circle().trim(from: 0, to: p).stroke(a.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: p)
            }
            Image(systemName: a.symbol).font(.system(size: size * (a.progress == nil || a.finished ? 0.85 : 0.5), weight: .semibold))
                .foregroundStyle(a.tint).contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .shadow(color: a.tint.opacity(0.45), radius: 3)
    }
}

/// One row per activity, for peek and the open notch.
struct ActivityRow: View {
    var a: LiveActivity
    var end: () -> Void
    var tap: (() -> Void)? = nil
    var reveal: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 9) {
            ActivityGlyph(a: a, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.title).font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(a.detail).font(Theme.font(11)).foregroundStyle(Theme.dim).lineLimit(1).contentTransition(.numericText())
            }
            Spacer(minLength: 4)
            Text(a.short).font(Theme.font(12, .semibold)).foregroundStyle(a.tint).monospacedDigit().contentTransition(.numericText())
            if let reveal {
                Button { Feedback.tap(); reveal() } label: { Image(systemName: "folder.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(a.tint).frame(width: 22, height: 22).glassCircle(interactive: true) }
                    .buttonStyle(PressStyle()).help("Show in Finder")
            }
            Button(action: end) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim) }
                .buttonStyle(.plain).help("Stop showing this")
        }
        .padding(.horizontal, 9).frame(height: 36)
        .overlay(alignment: .bottomLeading) {
            // How far along it is, as a line of light along the bottom edge.
            if let p = a.progress, !a.finished {
                GeometryReader { g in Capsule().fill(a.tint).frame(width: max(4, (g.size.width - 20) * p), height: 2).offset(x: 10, y: g.size.height - 3) }
                    .allowsHitTesting(false)
            }
        }
        .glass(12, tint: a.tint, interactive: tap != nil)
        .contentShape(Rectangle())
        .onTapGesture { if let tap { Feedback.tap(); tap() } }
    }
}

extension Color {
    /// A named tint from the brain: blue, green, orange, red, purple, pink, teal, yellow, indigo.
    static func named(_ name: String?) -> Color {
        switch (name ?? "").lowercased() {
        case "green": .green
        case "orange": .orange
        case "red": .red
        case "purple": .purple
        case "pink": .pink
        case "teal", "mint": .teal
        case "yellow": .yellow
        case "indigo": .indigo
        default: .blue
        }
    }
}
