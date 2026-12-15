import AppKit
import Vision
import ShuaCrewCore

/// The words on screen, read on this Mac (Vision's text recognizer, nothing sent anywhere). Shua's second pair of
/// eyes: where an app doesn't name its controls to the Mac (web pages, Electron apps, games) Shua can still wait for,
/// check and click what is written there, without asking the model for a picture and coordinates.
enum ScreenText {
    struct Line: Sendable {
        let text: String
        /// 0…1 of the picture, top-left origin.
        let box: CGRect
    }

    /// Lines of text in this picture. `accurate` reads small type better and takes longer (used before a click);
    /// fast is for watching for something to appear.
    nonisolated static func read(_ image: CGImage, accurate: Bool) async -> [Line] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = accurate ? .accurate : .fast
            request.usesLanguageCorrection = accurate
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { o -> Line? in
                guard let text = o.topCandidates(1).first?.string else { return nil }
                let b = o.boundingBox // bottom-left origin
                return Line(text: text, box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
            }
        }.value
    }

    /// Where `want` is written in this picture (0…1, top-left origin), and the line it was read from.
    nonisolated static func find(_ want: String, in image: CGImage, accurate: Bool = true) async -> (box: CGRect, line: String)? {
        let lines = await read(image, accurate: accurate)
        guard let hit = TextFind.find(want, in: lines.map { ($0.text, $0.box) }) else { return nil }
        return (hit.box, lines[hit.index].text)
    }
}
