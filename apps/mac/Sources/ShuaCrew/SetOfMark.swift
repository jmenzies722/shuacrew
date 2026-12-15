import AppKit
import CoreText
import ShuaCrewCore

/// Set-of-Mark tags on the model's copy of the screen: a thin box round each control and its number in a small pill,
/// matching the numbered list beside the picture, so the model can say "click 14" instead of estimating pixels.
/// Only the picture sent to the model is drawn on; the owner's screen is untouched.
enum SetOfMark {
    static let key = "shua.somTags"
    /// On by default (Settings → Shua → Hands).
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// A copy of `image` with the table's tags drawn on. Pixel boxes are in `image`'s own pixels.
    nonisolated static func draw(_ table: MarkTable, on image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Flip to top-left origin, like the boxes.
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, 10, nil)
        for e in table.entries {
            // A few strong colours, cycled, so neighbouring tags are told apart.
            let hue = CGFloat((e.id * 47) % 360) / 360
            let colour = NSColor(hue: hue, saturation: 0.85, brightness: 0.85, alpha: 1).cgColor
            ctx.setStrokeColor(colour.copy(alpha: 0.75)!)
            ctx.setLineWidth(1)
            ctx.stroke(e.box.insetBy(dx: 0.5, dy: 0.5))
            let label = NSAttributedString(string: "\(e.id)", attributes: [.font: font, .foregroundColor: NSColor.white])
            let line = CTLineCreateWithAttributedString(label)
            let tw = CTLineGetTypographicBounds(line, nil, nil, nil)
            let pill = CGRect(x: e.box.minX, y: max(0, e.box.minY - 1), width: CGFloat(tw) + 6, height: 12)
            ctx.setFillColor(colour.copy(alpha: 0.9)!)
            ctx.fill(pill)
            ctx.saveGState()
            // Text draws upright in a flipped context only if flipped back locally.
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: pill.minX + 3, y: pill.maxY - 3)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}
