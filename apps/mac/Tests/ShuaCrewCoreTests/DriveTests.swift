import XCTest
@testable import ShuaCrewCore

final class DriveTests: XCTestCase {
    func testRiskyControls() {
        for label in ["Send", "send now", "Submit", "Delete", "Delete Forever", "Move to Trash", "Purchase", "Buy Now", "Place order",
                      "Pay", "Check out", "Publish", "Post", "Merge pull request", "Transfer"] {
            XCTAssertNotNil(RiskyControl.reason(for: label), label)
        }
        for label in ["Sent", "Sender", "Posts", "Payment methods", "Settings", "Cancel", "Save", "Compose", "Buyer guide",
                      "Inbox", "Reply", "Deleted Items", "Open", ""] {
            XCTAssertNil(RiskyControl.reason(for: label), label)
        }
        // Not a button label: long text only counts in its first 40 characters.
        XCTAssertNil(RiskyControl.reason(for: "Read how our team thinks about the craft of writing and then send"))
    }

    func testSlippedBackstop() {
        XCTAssertEqual(RiskyControl.slipped(asked: "", found: "Send"), "Send")
        XCTAssertEqual(RiskyControl.slipped(asked: "the blue button", found: "Submit"), "Submit")
        XCTAssertNil(RiskyControl.slipped(asked: "Send", found: "Send")) // the brain already asked
        XCTAssertNil(RiskyControl.slipped(asked: "", found: "Save"))
    }

    func testSignatureChange() {
        let a = FrameSignature(columns: 4, rows: 1, cells: [10, 10, 10, 10])
        XCTAssertEqual(a.change(from: a), 0)
        XCTAssertEqual(FrameSignature(columns: 4, rows: 1, cells: [10, 10, 15, 200]).change(from: a), 0.25)
        XCTAssertEqual(a.change(from: FrameSignature(columns: 2, rows: 1, cells: [1, 1])), 1)
    }

    func testSettle() {
        let still = FrameSignature(columns: 2, rows: 1, cells: [0, 0])
        let moved = FrameSignature(columns: 2, rows: 1, cells: [0, 255])
        var s = Settle(at: 0, quiet: 0.25, limit: 1.6)
        XCTAssertEqual(s.feed(still, at: 0.05), .waiting)
        XCTAssertEqual(s.feed(moved, at: 0.1), .waiting) // the app reacted
        XCTAssertTrue(s.moved)
        XCTAssertEqual(s.feed(moved, at: 0.2), .waiting)
        XCTAssertEqual(s.state(at: 0.3), .waiting)
        XCTAssertEqual(s.state(at: 0.36), .settled)
        // A screen that keeps moving gives up at the limit.
        var busy = Settle(at: 0, quiet: 0.25, limit: 1)
        var t = 0.0, flip = false
        while t < 0.95 { t += 0.1; flip.toggle(); XCTAssertEqual(busy.feed(flip ? moved : still, at: t), .waiting) }
        XCTAssertEqual(busy.state(at: 1.0), .timedOut)
        // Nothing ever moves: settled after the quiet period, not before.
        let idle = Settle(at: 0, quiet: 0.25, limit: 1.6)
        XCTAssertEqual(idle.state(at: 0.2), .waiting)
        XCTAssertEqual(idle.state(at: 0.25), .settled)
    }

    func testStepParsing() {
        XCTAssertEqual(DriveStep.parse(["do": "click", "label": "OK"]).step?.args["label"], "OK")
        XCTAssertEqual(DriveStep.parse(["do": "click", "x": 10, "y": 20]).step?.args["x"], "10")
        XCTAssertNotNil(DriveStep.parse(["do": "click"]).error)
        XCTAssertNotNil(DriveStep.parse(["do": "dance"]).error)
        XCTAssertNotNil(DriveStep.parse(["do": "type"]).error)
        XCTAssertTrue(DriveStep(kind: .key, args: ["keys": "cmd + return"]).sendsByKey)
        XCTAssertFalse(DriveStep(kind: .key, args: ["keys": "return"]).sendsByKey)
    }

    func testTextFindPrefersExactLineAndSplitsToolbarLines() {
        let lines: [(text: String, box: CGRect)] = [
            ("Compose a new message to send", CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.02)),
            ("Compose  Inbox  Sent", CGRect(x: 0.0, y: 0.5, width: 0.2, height: 0.02)),
            ("Inbox", CGRect(x: 0.6, y: 0.3, width: 0.05, height: 0.02)),
        ]
        // An exact line wins over a longer one holding the same word.
        XCTAssertEqual(TextFind.find("inbox", in: lines)?.index, 2)
        // Several words, case and punctuation ignored.
        XCTAssertEqual(TextFind.find("New message", in: lines)?.index, 0)
        // Inside a toolbar line, the box is the word's share of the line, not the whole line.
        let compose = TextFind.find("Sent", in: lines)!
        XCTAssertEqual(compose.index, 1)
        XCTAssertGreaterThan(compose.box.minX, 0.15)
        XCTAssertLessThan(compose.box.width, 0.06)
        // Whole words only: "end" is not "send", and nothing missing is found.
        XCTAssertNil(TextFind.find("end", in: lines))
        XCTAssertNil(TextFind.find("Archive", in: lines))
        XCTAssertNil(TextFind.find("  ", in: lines))
        XCTAssertTrue(TextFind.contains("a new message", in: lines.map { $0.text }))
        // A row read in pieces: "Sable" and "File Edit" side by side still hold "Sable File".
        let split: [(text: String, box: CGRect)] = [
            ("Sable", CGRect(x: 0.03, y: 0.002, width: 0.025, height: 0.012)),
            ("File Edit View", CGRect(x: 0.062, y: 0.003, width: 0.07, height: 0.012)),
            ("File", CGRect(x: 0.5, y: 0.6, width: 0.02, height: 0.012)),
        ]
        let sable = TextFind.find("Sable File", in: split)
        XCTAssertNotNil(sable)
        XCTAssertLessThan(sable!.box.maxX, 0.09)
        // Words far apart on the same row are not one label.
        let apart: [(text: String, box: CGRect)] = [("Sable", CGRect(x: 0.03, y: 0.5, width: 0.025, height: 0.012)), ("File", CGRect(x: 0.8, y: 0.5, width: 0.02, height: 0.012))]
        XCTAssertNil(TextFind.find("Sable File", in: apart))
    }
}
