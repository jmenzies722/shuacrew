import ShuaCrewCore
import SwiftUI

/// Confetti dropping out of the notch when something you were waiting for finishes (a timer, a background task).
/// Drawn in one Canvas over the notch's own window, never clickable, gone in under two seconds.
struct ConfettiBurst: View {
    /// When the burst began (nil: nothing to draw, and no timeline running).
    var started: Date?
    var seed: Int
    var notch: CGSize
    var tint: Color

    var body: some View {
        if let started {
            TimelineView(.animation) { ctx in
                Canvas { g, size in
                    let t = ctx.date.timeIntervalSince(started)
                    let palette: [Color] = [tint, .white, Color(red: 1, green: 0.78, blue: 0.2), Color(red: 1, green: 0.35, blue: 0.55), Color(red: 0.35, green: 0.9, blue: 0.6), Color(red: 0.55, green: 0.5, blue: 1)]
                    for p in Confetti.pieces(at: t, seed: seed, width: notch.width) {
                        var piece = g
                        piece.translateBy(x: size.width / 2 + p.x, y: notch.height + p.y)
                        piece.rotate(by: .radians(p.spin))
                        piece.opacity = p.alpha
                        // Squashing the width with the spin makes a flat piece look like it's tumbling.
                        let w = p.wide * max(0.25, abs(cos(p.spin * 1.3)))
                        piece.fill(Path(roundedRect: CGRect(x: -w / 2, y: -p.tall / 2, width: w, height: p.tall), cornerRadius: 1.2), with: .color(palette[p.color % palette.count]))
                    }
                }
            }
            .allowsHitTesting(false)
            .transition(.identity)
        }
    }
}
