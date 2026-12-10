import ShuaCrewCore
import SwiftUI

/// The one offer on unlock: what it is, a button to take it, and a clear way to wave it off.
struct OfferStrip: View {
    var offer: UnlockOffer
    var take: () -> Void
    var dismiss: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: offer.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28).glassCircle(tint: Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(offer.title).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(offer.detail).font(Theme.font(11.5)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(action: take) {
                Text(offer.action).font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).fixedSize()
                    .padding(.horizontal, 12).frame(height: 28).glassCapsule(tint: Theme.accent, selected: true)
            }
            .buttonStyle(PressStyle())
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(hover ? Theme.ink : Theme.dim)
                    .frame(width: 26, height: 26).glassCircle(interactive: true)
            }
            .buttonStyle(PressStyle()).help("Not now").onHover { hover = $0 }
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 10).frame(height: 48)
        .glass(16, level: .raised)
    }
}
