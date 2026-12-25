import SwiftUI

/// The bar over a card while you edit a page: what it is, move it, add one under it, remove it.
struct CardArrangeBar: View {
    let title: String
    let icon: String
    let up: (() -> Void)?
    let down: (() -> Void)?
    let add: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: icon).foregroundStyle(DS.Palette.inkSoft).accessibilityHidden(true)
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            tool("arrow.up", "Move \(title) up", up)
            tool("arrow.down", "Move \(title) down", down)
            tool("plus", "Add a card under \(title)", add)
            tool("xmark", "Remove \(title)", remove)
        }
    }

    private func tool(_ icon: String, _ label: String, _ act: (() -> Void)?) -> some View {
        Button { act?(); Haptics.tap() } label: {
            Image(systemName: icon).font(.footnote.weight(.semibold)).frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(act == nil ? DS.Palette.inkSoft.opacity(0.4) : DS.Palette.accent)
        .disabled(act == nil).accessibilityLabel(label)
    }
}

extension View {
    /// The dashed outline around a card you can move.
    func cardArrangeFrame() -> some View {
        padding(10)
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(DS.Palette.inkSoft.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
            .contentShape(Rectangle())
    }
}
