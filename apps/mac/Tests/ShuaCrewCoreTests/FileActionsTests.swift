import Testing
@testable import ShuaCrewCore

@Suite struct FileActionsTests {
    @Test func kinds() {
        #expect(FileKind.of("/a/b.HEIC") == .image)
        #expect(FileKind.of("/a/clip.mov") == .video)
        #expect(FileKind.of("/a/report.docx") == .document)
        #expect(FileKind.of("/a/x", isFolder: true) == .folder)
        #expect(FileKind.of("/a/thing.xyz") == .other)
    }

    @Test func suggestionsFitTheFiles() {
        let one = FileActions.suggest([.image]).map(\.id)
        #expect(one.first == "to_jpg")
        #expect(one.contains("cutout") && !one.contains("images_to_pdf") && !one.contains("zip"))
        let pdfs = FileActions.suggest([.pdf, .pdf]).map(\.id)
        #expect(pdfs.first == "merge_pdf" && pdfs.contains("zip"))
        let mixed = FileActions.suggest([.image, .video]).map(\.id)
        #expect(mixed == ["summarize", "zip", "airdrop"])
        #expect(FileActions.suggest([]).isEmpty)
    }

    @Test func outputNeverOverwrites() {
        let taken: Set<String> = ["/d/photo.jpg", "/d/photo 2.jpg"]
        #expect(FileActions.output(for: "/d/photo.png", ext: "jpg", exists: { taken.contains($0) }) == "/d/photo 3.jpg")
        #expect(FileActions.output(for: "/d/photo.jpg", ext: "jpg", suffix: " small", exists: { _ in false }) == "/d/photo small.jpg")
        #expect(FileActions.output(for: "/d/a.jpg", ext: "jpg", exists: { _ in false }) == "/d/a 2.jpg")
    }
}
