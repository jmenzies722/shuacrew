import AppKit
import AVFoundation
import CoreAudio
import Vision
import ShuaCrewCore

/// Look to talk: glance at the notch and speak. The camera runs small (640×480, ~8 frames a second) and every frame
/// is read by Vision on this Mac and dropped; nothing is saved or sent. It pauses while the Mac is locked or asleep,
/// while another app is using the microphone (a call: you'd be looking at the camera on purpose), and in call apps.
final class LookToTalk: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let key = "shua.lookToTalk"
    static let calibrationKey = "shua.lookCalibration"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
    static var calibration: GazeCalibration? {
        get { UserDefaults.standard.data(forKey: calibrationKey).flatMap { try? JSONDecoder().decode(GazeCalibration.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: calibrationKey) }
    }

    /// 0…1 while you look (the notch glows with it), on the main thread.
    var onCharge: (@MainActor (Double) -> Void)?
    /// You looked long enough: start listening.
    var onLook: (@MainActor () -> Void)?
    /// Whether you're looking right now (used to cancel a look-started turn you then look away from).
    @MainActor private(set) var looking = false
    /// Calibration in progress: frames go here instead.
    private var collecting: ((GazeSample) -> Void)?
    /// Set from the main thread: Shua is busy, a call is on, the Mac is locked… frames are read but nothing fires.
    var paused = false

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "shua.gaze")
    private var dwell = GazeDwell(dwell: 0.6)
    private var model: GazeCalibration?
    private var lastFrame = Date.distantPast
    private var lastCharge = -1.0
    private(set) var running = false

    // MARK: on / off

    @MainActor func start() async -> String? {
        guard !running else { return nil }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return "Allow the camera for ShuaCrew in System Settings → Privacy & Security → Camera." }
        default: return "Allow the camera for ShuaCrew in System Settings → Privacy & Security → Camera."
        }
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return "This Mac has no built-in camera available." }
        model = Self.calibration
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        guard session.canAddInput(input) else { session.commitConfiguration(); return "The camera is busy." }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); return "The camera is busy." }
        session.addOutput(output)
        session.commitConfiguration()
        running = true
        queue.async { self.session.startRunning() }
        Log.line("look to talk: on (\(model == nil ? "not calibrated" : "calibrated"))")
        return nil
    }

    func stop() {
        guard running else { return }
        running = false
        queue.async { self.session.stopRunning(); self.dwell.reset() }
        Task { @MainActor in self.onCharge?(0); self.looking = false }
        Log.line("look to talk: off")
    }

    // MARK: calibration

    /// Gathers ~1.5 s of frames while you hold one look.
    func collect(seconds: Double = 1.5) async -> [GazeSample] {
        // The camera takes a moment to start: wait (up to 3 s) for its first frames before counting.
        let start = Date()
        while frames == 0, Date().timeIntervalSince(start) < 3 { try? await Task.sleep(for: .milliseconds(100)) }
        return await withCheckedContinuation { cont in
            queue.async {
                var got: [GazeSample] = []
                self.collecting = { got.append($0) }
                self.queue.asyncAfter(deadline: .now() + seconds) {
                    self.collecting = nil
                    cont.resume(returning: got)
                }
            }
        }
    }

    func use(_ calibration: GazeCalibration) {
        Self.calibration = calibration
        queue.async { self.model = calibration; self.dwell.reset() }
    }

    // MARK: frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        // ~8 a second is plenty for a 0.6 s look and keeps the cost tiny.
        guard now.timeIntervalSince(lastFrame) >= 0.12, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        lastFrame = now
        let read = Self.read(buffer)
        frames += 1
        if read != nil { faces += 1 }
        if let collecting { if let read { collecting(read) }; return }
        guard let model else { return }
        let isLooking = read.map(model.looking) == true
        let fired = dwell.feed(isLooking && !paused, at: now)
        let charge = paused ? 0 : dwell.charge
        // Only tell the UI when the glow visibly changes.
        if abs(charge - lastCharge) > 0.04 || (charge == 0) != (lastCharge == 0) || fired {
            lastCharge = charge
            Task { @MainActor in
                self.looking = isLooking
                self.onCharge?(charge)
                if fired { self.onLook?() }
            }
        } else if isLooking != lastLooking {
            Task { @MainActor in self.looking = isLooking }
        }
        lastLooking = isLooking
    }
    private var lastLooking = false
    /// Frames seen and faces read since the camera started (why a calibration got nothing).
    private(set) var frames = 0, faces = 0
    nonisolated(unsafe) static var lastMiss = ""

    /// The biggest face in the frame, as head pose plus where the pupils sit in the eyes. Nil if no face is close.
    private static func read(_ buffer: CVPixelBuffer) -> GazeSample? {
        // Head pose comes from the face-rectangles request (revision 3); the landmarks request gives the eyes.
        let rects = VNDetectFaceRectanglesRequest()
        rects.revision = VNDetectFaceRectanglesRequestRevision3
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .upMirrored)
        guard (try? handler.perform([rects, request])) != nil else { lastMiss = "vision failed"; return nil }
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { lastMiss = "no face"; return nil }
        guard face.boundingBox.width > 0.08 else { lastMiss = "face too far (\(Int(face.boundingBox.width * 100))%)"; return nil } // roughly arm's length
        let box = rects.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })
        let pitch = (face.pitch ?? box?.pitch)?.doubleValue ?? 0
        let yaw = (face.yaw ?? box?.yaw)?.doubleValue ?? 0
        guard let marks = face.landmarks else { lastMiss = "no eyes"; return nil }
        func inEye(_ eye: VNFaceLandmarkRegion2D?, _ pupil: VNFaceLandmarkRegion2D?) -> (Double, Double)? {
            guard let eye, let p = pupil?.normalizedPoints.first, eye.pointCount > 2 else { return nil }
            let pts = eye.normalizedPoints
            let minX = pts.map(\.x).min()!, maxX = pts.map(\.x).max()!, minY = pts.map(\.y).min()!, maxY = pts.map(\.y).max()!
            guard maxX - minX > 0.001, maxY - minY > 0.001 else { return nil }
            return (Double((p.x - minX) / (maxX - minX)), Double((p.y - minY) / (maxY - minY)))
        }
        let eyes = [inEye(marks.leftEye, marks.leftPupil), inEye(marks.rightEye, marks.rightPupil)].compactMap { $0 }
        guard !eyes.isEmpty else { lastMiss = "no pupils"; return nil }
        let px = eyes.map(\.0).reduce(0, +) / Double(eyes.count), py = eyes.map(\.1).reduce(0, +) / Double(eyes.count)
        return GazeSample(pitch: pitch, yaw: yaw, pupilY: py, pupilX: px)
    }

    // MARK: when to hold off

    /// Another app has the microphone open (FaceTime, Zoom, Meet in a browser…).
    static func micInUseElsewhere(ourselves: Bool) -> Bool {
        guard !ourselves else { return false }
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return false }
        var running: UInt32 = 0; size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    static let callApps: Set<String> = ["com.apple.FaceTime", "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.tinyspeck.slackmacgap.huddle", "com.cisco.webexmeetingsapp", "com.hnc.Discord"]
}
