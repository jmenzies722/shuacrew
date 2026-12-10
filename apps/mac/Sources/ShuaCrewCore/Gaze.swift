import Foundation

/// One camera frame read as where you're facing: head pitch and yaw (radians, from Vision) and where the pupils sit
/// inside the eyes (0 = bottom/left edge of the eye, 1 = top/right).
public struct GazeSample: Codable, Equatable, Sendable {
    public var pitch: Double, yaw: Double, pupilY: Double, pupilX: Double
    public init(pitch: Double, yaw: Double, pupilY: Double, pupilX: Double) {
        self.pitch = pitch; self.yaw = yaw; self.pupilY = pupilY; self.pupilX = pupilX
    }
    var values: [Double] { [pitch, yaw, pupilY, pupilX] }
}

/// What "looking at the notch" and "looking at your work" look like for you, learned in a few seconds of calibration.
/// Head pose alone can't tell the notch from the top of a document, so each person teaches it their own two looks.
public struct GazeCalibration: Codable, Equatable, Sendable {
    public var notch: [Double], screen: [Double], spread: [Double]

    /// Needs a handful of frames of each look; nil if the two looks can't be told apart.
    public init?(notch a: [GazeSample], screen b: [GazeSample]) {
        guard a.count >= 4, b.count >= 4 else { return nil }
        func mean(_ s: [GazeSample]) -> [Double] { (0..<4).map { i in s.map { $0.values[i] }.reduce(0, +) / Double(s.count) } }
        func sd(_ s: [GazeSample], _ m: [Double]) -> [Double] {
            (0..<4).map { i in (s.map { pow($0.values[i] - m[i], 2) }.reduce(0, +) / Double(s.count)).squareRoot() }
        }
        let ma = mean(a), mb = mean(b), sa = sd(a, ma), sb = sd(b, mb)
        // Floors stop one very still calibration from making the target impossibly small.
        let floors = [0.03, 0.03, 0.03, 0.03]
        let spread = (0..<4).map { max(floors[$0], (sa[$0] + sb[$0]) / 2) }
        // The two looks must differ by more than the wobble within each, or it would fire while you read.
        let gap = (0..<4).map { pow((ma[$0] - mb[$0]) / spread[$0], 2) }.reduce(0, +).squareRoot()
        guard gap >= 2.5 else { return nil }
        notch = ma; screen = mb; self.spread = spread
    }

    func distance(_ s: GazeSample, _ to: [Double]) -> Double {
        (0..<4).map { pow((s.values[$0] - to[$0]) / spread[$0], 2) }.reduce(0, +).squareRoot()
    }

    /// Closer to your notch look than your work look, and near it in absolute terms.
    public func looking(_ s: GazeSample) -> Bool {
        let dn = distance(s, notch), ds = distance(s, screen)
        return dn < 3.0 && dn < ds * 0.7
    }
}

/// Turns a stream of looking / not-looking frames into a smooth 0…1 "charge" and one trigger. The charge fills over
/// `dwell` seconds of looking and drains twice as fast; it fires once at full and won't fire again until you've
/// looked away.
public struct GazeDwell: Sendable {
    public var dwell: Double
    public private(set) var charge: Double = 0
    private var armed = true
    private var last: Date?

    public init(dwell: Double = 0.6) { self.dwell = dwell }

    /// Returns true on the frame the look counts.
    public mutating func feed(_ looking: Bool, at now: Date) -> Bool {
        let dt = min(0.25, max(0, now.timeIntervalSince(last ?? now)))
        last = now
        charge = looking ? min(1, charge + dt / dwell) : max(0, charge - 2 * dt / dwell)
        if charge == 0 { armed = true }
        guard armed, charge >= 1 else { return false }
        armed = false
        return true
    }

    public mutating func reset() { charge = 0; last = nil }
}
