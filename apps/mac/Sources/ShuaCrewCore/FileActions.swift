import Foundation

/// What a dropped file is, and what's worth doing with it. The notch shows the best few as one-tap actions; Shua's
/// brain can run any of them by name ("make these JPGs", "turn this video into a GIF").
public enum FileKind: String, Sendable, CaseIterable {
    case image, pdf, video, audio, document, spreadsheet, code, archive, folder, other

    public static func of(_ path: String, isFolder: Bool = false) -> FileKind {
        if isFolder { return .folder }
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "tif", "bmp", "webp", "avif": return .image
        case "pdf": return .pdf
        case "mov", "mp4", "m4v", "avi", "mkv", "webm", "3gp": return .video
        case "mp3", "m4a", "wav", "aiff", "aif", "aac", "flac", "caf", "ogg", "opus": return .audio
        case "doc", "docx", "rtf", "rtfd", "txt", "md", "markdown", "html", "htm", "odt", "pages", "webarchive": return .document
        case "csv", "tsv", "xlsx", "xls", "numbers", "json": return .spreadsheet
        case "swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt", "c", "h", "cpp", "m", "cs", "php", "sh", "sql", "yaml", "yml", "toml", "css", "scss": return .code
        case "zip", "tar", "gz", "tgz", "rar", "7z", "dmg": return .archive
        default: return .other
        }
    }
}

public struct FileAction: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let symbol: String
    /// Runs on the Mac in a moment (true) or goes to Shua's brain with the files (false).
    public let local: Bool
    public init(_ id: String, _ title: String, _ symbol: String, local: Bool = true) {
        self.id = id; self.title = title; self.symbol = symbol; self.local = local
    }
}

public enum FileActions {
    public static let all: [FileAction] = [
        // Images
        .init("to_jpg", "To JPG", "photo"), .init("to_png", "To PNG", "photo"), .init("to_heic", "To HEIC", "photo"),
        .init("compress_image", "Shrink", "arrow.down.right.and.arrow.up.left"), .init("resize_half", "Half size", "aspectratio"),
        .init("cutout", "Remove background", "person.crop.circle.badge.minus"), .init("ocr", "Copy text", "text.viewfinder"),
        .init("images_to_pdf", "Make a PDF", "doc.richtext"),
        // PDFs
        .init("compress_pdf", "Shrink PDF", "arrow.down.right.and.arrow.up.left"), .init("pdf_text", "Copy text", "text.alignleft"),
        .init("pdf_to_images", "Pages to PNG", "photo.on.rectangle"), .init("merge_pdf", "Merge", "rectangle.stack"),
        // Video
        .init("to_mp4", "To MP4", "film"), .init("compress_video", "Shrink video", "arrow.down.right.and.arrow.up.left"),
        .init("to_gif", "Make a GIF", "sparkles.tv"), .init("extract_audio", "Get the audio", "waveform"),
        // Audio
        .init("to_m4a", "To M4A", "waveform"), .init("to_wav", "To WAV", "waveform"), .init("transcribe", "Transcribe", "quote.bubble"),
        // Documents
        .init("doc_to_pdf", "To PDF", "doc.richtext"), .init("to_docx", "To Word", "doc.text"), .init("to_txt", "To text", "text.alignleft"),
        // Anything
        .init("zip", "Zip", "doc.zipper"), .init("unzip", "Unzip", "archivebox"), .init("airdrop", "AirDrop", "airplayaudio"),
        .init("copy_path", "Copy path", "link"),
        // Shua's brain
        .init("summarize", "Summarize", "text.badge.star", local: false), .init("explain", "Explain", "lightbulb", local: false),
        .init("review", "Review code", "checkmark.seal", local: false), .init("chart", "Chart it", "chart.bar.xaxis", local: false),
        .init("rename", "Smart rename", "character.cursor.ibeam", local: false), .init("tidy", "Tidy folder", "wand.and.stars", local: false),
        .init("describe", "What's this?", "eye", local: false),
    ]

    public static func named(_ id: String) -> FileAction? { all.first { $0.id == id } }

    /// The actions for these files, best first. Mixed drops get what fits every file, plus the actions for many files.
    public static func suggest(_ kinds: [FileKind]) -> [FileAction] {
        guard let first = kinds.first else { return [] }
        let same = kinds.allSatisfy { $0 == first }
        let many = kinds.count > 1
        var ids: [String]
        if same {
            switch first {
            case .image: ids = (many ? ["images_to_pdf"] : []) + ["to_jpg", "to_png", "compress_image", "cutout", "ocr", "resize_half", "to_heic", "describe", "rename"]
            case .pdf: ids = (many ? ["merge_pdf"] : []) + ["summarize", "compress_pdf", "pdf_text", "pdf_to_images", "rename"]
            case .video: ids = ["to_gif", "compress_video", "to_mp4", "extract_audio", "transcribe"]
            case .audio: ids = ["transcribe", "to_m4a", "to_wav", "summarize"]
            case .document: ids = ["summarize", "doc_to_pdf", "to_docx", "to_txt", "rename"]
            case .spreadsheet: ids = ["chart", "summarize"]
            case .code: ids = ["explain", "review"]
            case .archive: ids = ["unzip"]
            case .folder: ids = ["tidy", "zip"]
            case .other: ids = ["describe"]
            }
        } else {
            ids = ["summarize"]
        }
        ids += many || first == .folder ? ["zip", "airdrop"] : ["airdrop", "copy_path"]
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.compactMap(named)
    }

    /// Where a converted file goes: next to the original, never over anything ("photo.png" → "photo.jpg",
    /// or "photo 2.jpg" if that's taken).
    public static func output(for source: String, ext: String, suffix: String = "", exists: (String) -> Bool) -> String {
        let dir = (source as NSString).deletingLastPathComponent
        let base = ((source as NSString).lastPathComponent as NSString).deletingPathExtension + suffix
        var path = (dir as NSString).appendingPathComponent(ext.isEmpty ? base : "\(base).\(ext)")
        var n = 2
        while exists(path) || path == source {
            path = (dir as NSString).appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return path
    }
}
