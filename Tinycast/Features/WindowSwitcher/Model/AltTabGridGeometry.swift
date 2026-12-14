import CoreGraphics
import Foundation

enum AltTabDirection: Equatable, Sendable {
    case next
    case previous
    case left
    case right
    case up
    case down
}

struct AltTabLayout: Equatable, Sendable {
    let style: AltTabAppearanceStyle
    let columns: Int
    let rows: Int
    let itemSize: CGSize
    let spacing: CGFloat
    let inset: CGFloat
    let footerHeight: CGFloat
    let panelSize: CGSize
    let needsScrolling: Bool
}

enum AltTabGridGeometry {
    static func layout(
        itemCount: Int, style: AltTabAppearanceStyle, visibleFrame: CGRect, scale: CGFloat
    ) -> AltTabLayout {
        let count = max(itemCount, 1)
        let spacing = (10 * scale).rounded()
        let inset = (14 * scale).rounded()
        let footerHeight = (34 * scale).rounded()
        let maxPanelWidth = max((360 * scale).rounded(), (visibleFrame.width * 0.84).rounded())
        let maxPanelHeight = max((220 * scale).rounded(), (visibleFrame.height * 0.76).rounded())

        let itemSize: CGSize
        let columns: Int
        switch style {
        case .thumbnails:
            let cardWidth = (216 * scale).rounded()
            let cardHeight = (164 * scale).rounded()
            itemSize = CGSize(width: cardWidth, height: cardHeight)
            let availableWidth = max(cardWidth, maxPanelWidth - inset * 2)
            let maxColumns = max(1, Int(((availableWidth + spacing) / (cardWidth + spacing)).rounded(.down)))
            columns = min(count, maxColumns)
        case .titles:
            let rowWidth = min((520 * scale).rounded(), max(280, maxPanelWidth - inset * 2))
            let rowHeight = (40 * scale).rounded()
            itemSize = CGSize(width: rowWidth, height: rowHeight)
            columns = 1
        case .appIcons:
            let tileWidth = (92 * scale).rounded()
            let tileHeight = (100 * scale).rounded()
            itemSize = CGSize(width: tileWidth, height: tileHeight)
            let availableWidth = max(tileWidth, maxPanelWidth - inset * 2)
            let maxColumns = max(1, Int(((availableWidth + spacing) / (tileWidth + spacing)).rounded(.down)))
            columns = min(count, maxColumns)
        }

        let rows = (count + columns - 1) / columns
        let contentWidth = CGFloat(columns) * itemSize.width + CGFloat(max(0, columns - 1)) * spacing
        let contentHeight = CGFloat(rows) * itemSize.height + CGFloat(max(0, rows - 1)) * spacing
        let rawPanelWidth = contentWidth + inset * 2
        let panelWidth = max(min(rawPanelWidth, maxPanelWidth), style == .titles ? rawPanelWidth : (320 * scale).rounded())
        let rawPanelHeight = contentHeight + inset * 2 + footerHeight
        let needsScrolling = rawPanelHeight > maxPanelHeight
        let panelHeight = min(rawPanelHeight, maxPanelHeight)

        return AltTabLayout(
            style: style,
            columns: columns,
            rows: rows,
            itemSize: itemSize,
            spacing: spacing,
            inset: inset,
            footerHeight: footerHeight,
            panelSize: CGSize(width: panelWidth, height: panelHeight),
            needsScrolling: needsScrolling)
    }

    static func step(from index: Int, direction: AltTabDirection, count: Int, columns: Int) -> Int {
        guard count > 0 else { return 0 }
        let current = min(max(index, 0), count - 1)
        let cols = max(1, columns)
        switch direction {
        case .next, .right:
            return (current + 1) % count
        case .previous, .left:
            return (current - 1 + count) % count
        case .down:
            let next = current + cols
            if next < count { return next }
            return current % cols
        case .up:
            let prev = current - cols
            if prev >= 0 { return prev }
            let col = current % cols
            let lastRowStart = ((count - 1) / cols) * cols
            let candidate = lastRowStart + col
            return candidate < count ? candidate : max(0, candidate - cols)
        }
    }
}
