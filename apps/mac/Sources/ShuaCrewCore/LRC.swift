import Foundation

/// Time-synced lyrics (the LRC format: "[01:23.45] a line"), parsed into lines in time order.
public struct LRC: Sendable, Equatable {
    public struct Line: Sendable, Equatable, Identifiable {
        public let time: Double
        public let text: String
        public var id: Double { time }
    }
    public let lines: [Line]

    public init(_ source: String) {
        var out: [Line] = []
        for raw in source.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [Double] = []
            // One line can carry several stamps: "[00:12.00][01:40.00] chorus".
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let stamp = rest[rest.index(after: rest.startIndex)..<close]
                let parts = stamp.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { times.append(m * 60 + s) }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for t in times { out.append(Line(time: t, text: text)) }
        }
        lines = out.sorted { $0.time < $1.time }
    }

    /// The line being sung at `time` (nil before the first one).
    public func index(at time: Double) -> Int? {
        var lo = 0, hi = lines.count - 1, found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= time { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }
}
