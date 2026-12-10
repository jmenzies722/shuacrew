import AppKit
import AVFoundation
import CoreImage
import ImageIO
import PDFKit
import ShuaCrewCore
import Speech
import UniformTypeIdentifiers
import Vision

/// The hands for dropped files: converting, shrinking, cutting out, reading text, GIFs, merging, zipping, AirDrop.
/// Everything runs on this Mac. New files go next to the originals (never over anything) and "undo that" moves
/// them to the Trash.
enum FileWorks {
    struct Outcome: Sendable {
        var ok = true
        var message: String
        var outputs: [String] = []
    }

    /// Runs one action on the files. `progress` gets 0…1 for the slow ones (video).
    static func run(_ id: String, _ paths: [String], progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Outcome {
        let files = paths.map { ($0 as NSString).expandingTildeInPath }.filter { FileManager.default.fileExists(atPath: $0) }
        guard !files.isEmpty else { return Outcome(ok: false, message: "I can't find those files any more.") }
        do {
            var out: Outcome
            switch id {
            case "to_jpg": out = try each(files) { try image($0, to: .jpeg, ext: "jpg") }
            case "to_png": out = try each(files) { try image($0, to: .png, ext: "png") }
            case "to_heic": out = try each(files) { try image($0, to: .heic, ext: "heic") }
            case "compress_image": out = try each(files) { try image($0, to: .jpeg, ext: "jpg", suffix: " small", maxSide: 2560, quality: 0.62) }
            case "resize_half": out = try each(files) { try image($0, to: nil, ext: nil, suffix: " half", scale: 0.5) }
            case "cutout": out = try each(files) { try cutout($0) }
            case "ocr": out = try await copied(files.asyncMap { try await recognizeText($0) }, what: "text")
            case "images_to_pdf": out = try imagesToPDF(files)
            case "compress_pdf": out = try each(files) { try shrinkPDF($0) }
            case "pdf_text": out = try await copied(files.map { PDFDocument(url: URL(fileURLWithPath: $0))?.string ?? "" }, what: "text")
            case "pdf_to_images": out = try each(files) { try pdfPages($0) }
            case "merge_pdf": out = try merge(files)
            case "to_mp4": out = try await exportEach(files, preset: AVAssetExportPresetHighestQuality, type: .mp4, ext: "mp4", progress: progress)
            case "compress_video": out = try await exportEach(files, preset: AVAssetExportPreset1280x720, type: .mp4, ext: "mp4", suffix: " small", progress: progress)
            case "extract_audio", "to_m4a": out = try await exportEach(files, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", progress: progress)
            case "to_gif": out = Outcome(message: "")
                for f in files { out.outputs.append(try await gif(f, progress: progress)) }
            case "to_wav": out = try each(files) { f in
                    let o = FileActions.output(for: f, ext: "wav", exists: exists)
                    try tool("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16", f, o]); return o
                }
            case "transcribe": out = try await copied(files.asyncMap { try await transcribe($0) }, what: "transcript")
            case "doc_to_pdf": out = Outcome(message: "")
                for f in files { out.outputs.append(try await docToPDF(f)) }
            case "to_docx": out = try each(files) { f in
                    let o = FileActions.output(for: f, ext: "docx", exists: exists)
                    try tool("/usr/bin/textutil", ["-convert", "docx", "-output", o, f]); return o
                }
            case "to_txt": out = try each(files) { f in
                    let o = FileActions.output(for: f, ext: "txt", exists: exists)
                    try tool("/usr/bin/textutil", ["-convert", "txt", "-output", o, f]); return o
                }
            case "zip": out = try zip(files)
            case "unzip": out = try each(files) { f in
                    let o = FileActions.output(for: f, ext: "", exists: exists)
                    try tool("/usr/bin/ditto", ["-x", "-k", f, o]); return o
                }
            case "airdrop":
                let ok = await MainActor.run { () -> Bool in
                    guard let s = NSSharingService(named: .sendViaAirDrop) else { return false }
                    let urls = files.map { URL(fileURLWithPath: $0) }
                    guard s.canPerform(withItems: urls) else { return false }
                    s.perform(withItems: urls); return true
                }
                return ok ? Outcome(message: "Pick who to AirDrop to.") : Outcome(ok: false, message: "AirDrop isn't available right now (Wi-Fi and Bluetooth need to be on).")
            case "copy_path":
                await MainActor.run { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(files.joined(separator: "\n"), forType: .string) }
                return Outcome(message: files.count == 1 ? "Copied the path." : "Copied \(files.count) paths.")
            default: return Outcome(ok: false, message: "I don't know how to \(id.replacingOccurrences(of: "_", with: " ")) yet.")
            }
            if out.message.isEmpty { out.message = summary(out.outputs) }
            let made = out.outputs
            await MainActor.run { for o in made { UndoLog.shared.record(.file(path: o, backup: nil), "made \((o as NSString).lastPathComponent)") } }
            return out
        } catch {
            return Outcome(ok: false, message: error.localizedDescription)
        }
    }

    // MARK: helpers

    struct Failure: LocalizedError { let errorDescription: String? ; init(_ s: String) { errorDescription = s } }
    static let exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }

    private static func each(_ files: [String], _ body: (String) throws -> String) throws -> Outcome {
        Outcome(message: "", outputs: try files.map(body))
    }

    private static func copied(_ texts: [String], what: String) async throws -> Outcome {
        let all = texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !all.isEmpty else { throw Failure("I couldn't find any \(what) in that.") }
        await MainActor.run { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(all, forType: .string) }
        let words = all.split(whereSeparator: \.isWhitespace).count
        let preview = all.count > 140 ? String(all.prefix(140)) + "…" : all
        return Outcome(message: "Copied the \(what) (\(words) words): \(preview)")
    }

    private static func summary(_ outputs: [String]) -> String {
        guard let first = outputs.first else { return "Done." }
        let size = outputs.map(bytes).reduce(0, +)
        let bytes = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        return outputs.count == 1 ? "Made \((first as NSString).lastPathComponent) (\(bytes))." : "Made \(outputs.count) files (\(bytes))."
    }

    /// A file's size, or everything inside a folder.
    private static func bytes(_ path: String) -> Int64 {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir) else { return 0 }
        if !dir.boolValue { return (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 ?? 0 }
        let items = FileManager.default.enumerator(atPath: path)?.allObjects as? [String] ?? []
        return items.map { (try? FileManager.default.attributesOfItem(atPath: (path as NSString).appendingPathComponent($0)))?[.size] as? Int64 ?? 0 }.reduce(0, +)
    }

    @discardableResult
    private static func tool(_ path: String, _ args: [String], cwd: String? = nil) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let pipe = Pipe(); p.standardError = pipe; p.standardOutput = pipe
        try p.run(); p.waitUntilExit()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard p.terminationStatus == 0 else { throw Failure("\((path as NSString).lastPathComponent) failed: \(text.prefix(200))") }
        return text
    }

    // MARK: images

    private static func image(_ f: String, to type: UTType?, ext: String?, suffix: String = "", maxSide: CGFloat? = nil, scale: CGFloat? = nil, quality: CGFloat = 0.9) throws -> String {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: f) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { throw Failure("That doesn't look like an image I can read.") }
        let w = props[kCGImagePropertyPixelWidth] as? CGFloat ?? 0, h = props[kCGImagePropertyPixelHeight] as? CGFloat ?? 0
        var side = max(w, h)
        if let scale { side = (side * scale).rounded() }
        if let maxSide { side = min(side, maxSide) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(side, 1)]
        guard var img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { throw Failure("I couldn't read that image.") }
        let srcType = (CGImageSourceGetType(src) as String?).flatMap { UTType($0) } ?? .png
        let target = type ?? srcType
        let outExt = ext ?? (target.preferredFilenameExtension ?? "png")
        // JPEG has no transparency: put see-through images on white rather than black.
        if target == .jpeg, img.alphaInfo != .none, img.alphaInfo != .noneSkipLast, img.alphaInfo != .noneSkipFirst,
           let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            if let flat = ctx.makeImage() { img = flat }
        }
        if target == srcType && suffix.isEmpty && scale == nil && maxSide == nil { throw Failure("It's already a \(outExt.uppercased()).") }
        let out = FileActions.output(for: f, ext: outExt, suffix: suffix, exists: exists)
        try write(img, to: out, type: target, quality: quality)
        return out
    }

    private static func write(_ img: CGImage, to path: String, type: UTType, quality: CGFloat = 0.9) throws {
        guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, type.identifier as CFString, 1, nil) else { throw Failure("This Mac can't write \(type.preferredFilenameExtension ?? "that format").") }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("Couldn't save \((path as NSString).lastPathComponent).") }
    }

    private static func cutout(_ f: String) throws -> String {
        let handler = VNImageRequestHandler(url: URL(fileURLWithPath: f))
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw Failure("I couldn't find a subject to cut out.") }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true)
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let img = CIContext().createCGImage(ci, from: ci.extent) else { throw Failure("Couldn't make the cut-out.") }
        let out = FileActions.output(for: f, ext: "png", suffix: " cutout", exists: exists)
        try write(img, to: out, type: .png)
        return out
    }

    private static func recognizeText(_ f: String) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // Read it on white: text on a see-through background reads as black on black.
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: f) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              case let k = img.width < 1600 ? 3 : 1, // small text reads far better enlarged
              let ctx = CGContext(data: nil, width: img.width * k, height: img.height * k, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("I couldn't read that image.") }
        ctx.interpolationQuality = .high
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: img.width * k, height: img.height * k))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width * k, height: img.height * k))
        guard let flat = ctx.makeImage() else { throw Failure("I couldn't read that image.") }
        try VNImageRequestHandler(cgImage: flat).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func imagesToPDF(_ files: [String]) throws -> Outcome {
        let doc = PDFDocument()
        for f in files { if let img = NSImage(contentsOfFile: f), let page = PDFPage(image: img) { doc.insert(page, at: doc.pageCount) } }
        guard doc.pageCount > 0 else { throw Failure("I couldn't read those images.") }
        let out = FileActions.output(for: files[0], ext: "pdf", suffix: files.count > 1 ? " and \(files.count - 1) more" : "", exists: exists)
        guard doc.write(to: URL(fileURLWithPath: out)) else { throw Failure("Couldn't save the PDF.") }
        return Outcome(message: "", outputs: [out])
    }

    // MARK: PDFs

    private static func shrinkPDF(_ f: String) throws -> String {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: f)) else { throw Failure("I couldn't open that PDF.") }
        let out = FileActions.output(for: f, ext: "pdf", suffix: " small", exists: exists)
        guard doc.write(to: URL(fileURLWithPath: out), withOptions: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]) else { throw Failure("Couldn't save the smaller PDF.") }
        let before = (try? FileManager.default.attributesOfItem(atPath: f))?[.size] as? Int64 ?? 0
        let after = (try? FileManager.default.attributesOfItem(atPath: out))?[.size] as? Int64 ?? 0
        if after >= before { try? FileManager.default.removeItem(atPath: out); throw Failure("That PDF is already as small as I can make it.") }
        return out
    }

    private static func pdfPages(_ f: String) throws -> String {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: f)) else { throw Failure("I couldn't open that PDF.") }
        let folder = FileActions.output(for: f, ext: "", suffix: " pages", exists: exists)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for i in 0..<min(doc.pageCount, 300) {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let img = page.thumbnail(of: CGSize(width: box.width * 2, height: box.height * 2), for: .mediaBox)
            if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                try write(cg, to: (folder as NSString).appendingPathComponent(String(format: "Page %03d.png", i + 1)), type: .png)
            }
        }
        return folder
    }

    private static func merge(_ files: [String]) throws -> Outcome {
        let doc = PDFDocument()
        for f in files {
            guard let d = PDFDocument(url: URL(fileURLWithPath: f)) else { throw Failure("I couldn't open \((f as NSString).lastPathComponent).") }
            for i in 0..<d.pageCount { if let p = d.page(at: i) { doc.insert(p, at: doc.pageCount) } }
        }
        let out = FileActions.output(for: files[0], ext: "pdf", suffix: " merged", exists: exists)
        guard doc.write(to: URL(fileURLWithPath: out)) else { throw Failure("Couldn't save the merged PDF.") }
        return Outcome(message: "Merged \(files.count) PDFs into \((out as NSString).lastPathComponent) (\(doc.pageCount) pages).", outputs: [out])
    }

    // MARK: video and audio

    private static func exportEach(_ files: [String], preset: String, type: AVFileType, ext: String, suffix: String = "", progress: @escaping @Sendable (Double) -> Void) async throws -> Outcome {
        var outs: [String] = []
        for (i, f) in files.enumerated() {
            let asset = AVURLAsset(url: URL(fileURLWithPath: f))
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure("I can't convert \((f as NSString).lastPathComponent) that way.") }
            let out = FileActions.output(for: f, ext: ext, suffix: suffix, exists: exists)
            let watch = Task {
                for await state in session.states(updateInterval: 0.25) {
                    if case .exporting(let p) = state { progress((Double(i) + p.fractionCompleted) / Double(files.count)) }
                }
            }
            defer { watch.cancel() }
            try await session.export(to: URL(fileURLWithPath: out), as: type)
            outs.append(out)
        }
        return Outcome(message: "", outputs: outs)
    }

    /// A looping GIF of the first eight seconds, 480 px wide at 12 frames a second.
    private static func gif(_ f: String, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let asset = AVURLAsset(url: URL(fileURLWithPath: f))
        let length = min(try await asset.load(.duration).seconds, 8)
        guard length > 0 else { throw Failure("That video has no frames I can use.") }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 24)
        let fps = 12.0, count = max(1, Int(length * fps))
        let times = (0..<count).map { CMTime(seconds: Double($0) / fps, preferredTimescale: 600) }
        let out = FileActions.output(for: f, ext: "gif", exists: exists)
        guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw Failure("Couldn't start the GIF.") }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        var done = 0
        for await result in gen.images(for: times) {
            if let img = try? result.image { CGImageDestinationAddImage(dest, img, frame) }
            done += 1; progress(Double(done) / Double(count))
        }
        guard CGImageDestinationFinalize(dest) else { throw Failure("Couldn't save the GIF.") }
        return out
    }

    private static func transcribe(_ f: String) async throws -> String {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw Failure("Speech recognition is off for ShuaCrew (Settings → Permissions).") }
        guard let rec = SFSpeechRecognizer(), rec.isAvailable else { throw Failure("Speech recognition isn't available right now.") }
        let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: f))
        request.requiresOnDeviceRecognition = rec.supportsOnDeviceRecognition
        request.addsPunctuation = true
        return try await withCheckedThrowingContinuation { cont in
            var finished = false
            rec.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let error { finished = true; cont.resume(throwing: error); return }
                if let result, result.isFinal { finished = true; cont.resume(returning: result.bestTranscription.formattedString) }
            }
        }
    }

    // MARK: documents and archives

    @MainActor
    private static func docToPDF(_ f: String) async throws -> String {
        let url = URL(fileURLWithPath: f)
        var text: NSAttributedString?
        if ["md", "markdown"].contains(url.pathExtension.lowercased()), let s = try? String(contentsOf: url, encoding: .utf8) {
            text = try? NSAttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        }
        if text == nil { text = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) }
        guard let text else { throw Failure("I can't read \(url.lastPathComponent) to make a PDF.") }
        let out = FileActions.output(for: f, ext: "pdf", exists: exists)
        let info = NSPrintInfo(dictionary: [.jobSavingURL: URL(fileURLWithPath: out)])
        info.jobDisposition = .save
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
        info.isVerticallyCentered = false
        let width = info.paperSize.width - 108
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 10))
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false; op.showsProgressPanel = false
        guard op.run(), exists(out) else { throw Failure("Couldn't make the PDF.") }
        return out
    }

    private static func zip(_ files: [String]) throws -> Outcome {
        let dirs = Set(files.map { ($0 as NSString).deletingLastPathComponent })
        let first = files[0]
        let out = FileActions.output(for: files.count == 1 ? first : (first as NSString).deletingLastPathComponent + "/Archive", ext: "zip", exists: exists)
        if files.count == 1 {
            try tool("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", first, out])
        } else if dirs.count == 1, let dir = dirs.first {
            try tool("/usr/bin/zip", ["-r", "-q", "-X", out] + files.map { ($0 as NSString).lastPathComponent }, cwd: dir)
        } else {
            try tool("/usr/bin/zip", ["-r", "-q", "-X", "-j", out] + files)
        }
        return Outcome(message: "", outputs: [out])
    }
}

extension Array {
    func asyncMap<T>(_ body: (Element) async throws -> T) async rethrows -> [T] {
        var out: [T] = []
        for e in self { out.append(try await body(e)) }
        return out
    }
}
