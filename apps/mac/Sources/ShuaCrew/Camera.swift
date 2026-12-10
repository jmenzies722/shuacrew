import AppKit
import AVFoundation

/// One photo from the Mac's camera, only when Shua is asked to look (the green camera light shows while it's on, about
/// a second). Nothing is recorded or kept: the frame goes to Shua and is gone.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Failure: Error, CustomStringConvertible {
        case off, notAllowed, noCamera, noFrame
        var description: String {
            switch self {
            case .off: "The camera is turned off for Shua in Settings."
            case .notAllowed: "ShuaCrew isn't allowed to use the camera. Turn it on in System Settings → Privacy & Security → Camera."
            case .noCamera: "This Mac has no camera available right now."
            case .noFrame: "The camera didn't give a picture in time."
            }
        }
    }

    static var enabled: Bool { UserDefaults.standard.object(forKey: "shua.camera") as? Bool ?? true }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "shua.camera")
    private var frames = 0
    private var done: ((CGImage?) -> Void)?

    /// A JPEG (base64), about 1280 px wide.
    static func snap() async throws -> String {
        guard enabled else { throw Failure.off }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw Failure.notAllowed }
        default: throw Failure.notAllowed
        }
        let camera = Camera()
        guard let image = try await camera.capture() else { throw Failure.noFrame }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { throw Failure.noFrame }
        return jpeg.base64EncodedString()
    }

    private func capture() async throws -> CGImage? {
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices.first
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { throw Failure.noCamera }
        session.sessionPreset = .hd1280x720
        guard session.canAddInput(input) else { throw Failure.noCamera }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw Failure.noCamera }
        session.addOutput(output)
        return await withCheckedContinuation { (cont: CheckedContinuation<CGImage?, Never>) in
            queue.async {
                var finished = false
                self.done = { image in
                    guard !finished else { return }
                    finished = true
                    self.session.stopRunning()
                    cont.resume(returning: image)
                }
                self.session.startRunning()
                // Give up after 4 s rather than hang Shua.
                self.queue.asyncAfter(deadline: .now() + 4) { self.done?(nil) }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames += 1
        // The first frames come out dark while the sensor sets its exposure; take a later one.
        guard frames >= 12, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let ci = CIImage(cvPixelBuffer: buffer)
        let image = CIContext().createCGImage(ci, from: ci.extent)
        done?(image)
    }
}
