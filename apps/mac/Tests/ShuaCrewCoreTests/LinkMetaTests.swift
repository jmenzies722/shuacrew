import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct LinkMetaTests {
    let base = URL(string: "https://example.org/blog/post")!

    @Test func findsThePreviewImageInEitherAttributeOrder() {
        let a = #"<head><meta property="og:image" content="https://cdn.example.org/a.png?x=1&amp;y=2"></head>"#
        #expect(LinkMeta.imageURL(inHTML: a, base: base)?.absoluteString == "https://cdn.example.org/a.png?x=1&y=2")
        let b = "<meta content='/img/b.jpg' name='twitter:image' />"
        #expect(LinkMeta.imageURL(inHTML: b, base: base)?.absoluteString == "https://example.org/img/b.jpg")
    }

    @Test func prefersOpenGraphAndSkipsWhatItMayNotFetch() {
        let html = #"<meta name="twitter:image" content="https://t.example.org/t.png"><meta property="og:image" content="https://o.example.org/o.png">"#
        #expect(LinkMeta.imageURL(inHTML: html, base: base)?.host == "o.example.org")
        let local = #"<meta property="og:image" content="http://192.168.1.4/a.png"><meta name="twitter:image" content="https://ok.example.org/t.png">"#
        #expect(LinkMeta.imageURL(inHTML: local, base: base)?.host == "ok.example.org")
        #expect(LinkMeta.imageURL(inHTML: "<meta property=\"og:title\" content=\"x\">", base: base) == nil)
    }

    @Test func decodesAddressesWrittenAsCharacterReferences() {
        let html = #"<meta property="og:image" content="https&#x3a;&#x2f;&#x2f;www.nps.gov&#x2f;common&#x2f;a&#45;b.jpg" />"#
        #expect(LinkMeta.imageURL(inHTML: html, base: base)?.absoluteString == "https://www.nps.gov/common/a-b.jpg")
        #expect(LinkMeta.decodeEntities("a &amp; b &lt;c&gt; &nope; &#x110000;") == "a & b <c> &nope; &#x110000;")
    }

    @Test func onlyPublicHttpsPagesAreFetched() {
        for ok in ["https://www.swift.org/blog/", "https://sub.example.co.uk/x"] { #expect(LinkMeta.isPublicWeb(URL(string: ok)!)) }
        for no in ["http://example.org", "https://localhost/x", "https://127.0.0.1/x", "https://10.0.0.5/", "https://printer.local/", "https://[::1]/",
                   "https://nas/", "file:///etc/passwd", "https://user:pw@example.org/", "https://box.internal/"] {
            #expect(!LinkMeta.isPublicWeb(URL(string: no)!), "\(no)")
        }
    }
}
