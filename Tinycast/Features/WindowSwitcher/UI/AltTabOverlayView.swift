import SwiftUI

struct AltTabOverlayView: View {
    @Environment(\.metrics) private var metrics
    let session: AltTabSession
    let onSelect: (Int, Bool) -> Void
    let onClose: (AltTabWindowItem) -> Void

    private var selectedItem: AltTabWindowItem? {
        session.item(at: session.selectedIndex)
    }

    var body: some View {
        let layout = session.layout ?? AltTabGridGeometry.layout(
            itemCount: session.items.count, style: session.style,
            visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 800), scale: metrics.scale)

        VStack(spacing: 0) {
            content(layout: layout)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer(height: layout.footerHeight, inset: layout.inset)
        }
        .frame(width: layout.panelSize.width, height: layout.panelSize.height)
        .background(Theme.Colors.panelScrim)
        .background(GlassEffectView())
        .clipShape(RoundedRectangle(cornerRadius: metrics.radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.panel, style: .continuous)
                .strokeBorder(Theme.Colors.border, lineWidth: Theme.Size.hairline)
        )
        .motionScope()
    }

    @ViewBuilder
    private func content(layout: AltTabLayout) -> some View {
        let scrollContent = ScrollViewReader { proxy in
            ScrollView {
                switch layout.style {
                case .thumbnails:
                    thumbnailGrid(layout: layout)
                case .titles:
                    titlesList(layout: layout)
                case .appIcons:
                    appIconsGrid(layout: layout)
                }
            }
            .scrollDisabled(!layout.needsScrolling)
            .hideNativeScrollers()
            .onChange(of: session.selectedIndex) { _, newIndex in
                guard let id = session.item(at: newIndex)?.id else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }

        if layout.needsScrolling {
            scrollContent.edgeDissolve()
        } else {
            scrollContent
        }
    }

    private func thumbnailGrid(layout: AltTabLayout) -> some View {
        let gridColumns = Array(
            repeating: GridItem(.fixed(layout.itemSize.width), spacing: layout.spacing),
            count: layout.columns)
        return LazyVGrid(columns: gridColumns, spacing: layout.spacing) {
            ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                AltTabThumbnailCard(
                    item: item,
                    thumbnail: item.windowID.flatMap { session.thumbnails[$0] },
                    size: layout.itemSize,
                    selected: index == session.selectedIndex,
                    onHover: {
                        if $0, session.shouldSelectOnHover(pointerAt: NSEvent.mouseLocation) {
                            onSelect(index, false)
                        }
                    },
                    onTap: { onSelect(index, true) },
                    onClose: { onClose(item) }
                )
                .id(item.id)
            }
        }
        .padding(layout.inset)
    }

    private func titlesList(layout: AltTabLayout) -> some View {
        LazyVStack(spacing: layout.spacing) {
            ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                AltTabTitleRow(
                    item: item,
                    height: layout.itemSize.height,
                    selected: index == session.selectedIndex,
                    onHover: {
                        if $0, session.shouldSelectOnHover(pointerAt: NSEvent.mouseLocation) {
                            onSelect(index, false)
                        }
                    },
                    onTap: { onSelect(index, true) },
                    onClose: { onClose(item) }
                )
                .id(item.id)
            }
        }
        .padding(layout.inset)
    }

    private func appIconsGrid(layout: AltTabLayout) -> some View {
        let gridColumns = Array(
            repeating: GridItem(.fixed(layout.itemSize.width), spacing: layout.spacing),
            count: layout.columns)
        return LazyVGrid(columns: gridColumns, spacing: layout.spacing) {
            ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                AltTabIconTile(
                    item: item,
                    size: layout.itemSize,
                    selected: index == session.selectedIndex,
                    onHover: {
                        if $0, session.shouldSelectOnHover(pointerAt: NSEvent.mouseLocation) {
                            onSelect(index, false)
                        }
                    },
                    onTap: { onSelect(index, true) }
                )
                .id(item.id)
            }
        }
        .padding(layout.inset)
    }

    private func footer(height: CGFloat, inset: CGFloat) -> some View {
        HStack(spacing: metrics.spacing.md) {
            if let selectedItem {
                Text(selectedItem.appName)
                    .font(metrics.typography.bar)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .lineLimit(1)
                if selectedItem.displayTitle != selectedItem.appName {
                    Text(selectedItem.displayTitle)
                        .font(metrics.typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: metrics.spacing.md)
            HStack(spacing: metrics.spacing.sm) {
                actionHint("W", String(localized: "Close"))
                actionHint("M", String(localized: "Minimize"))
                actionHint("H", String(localized: "Hide"))
                actionHint("Q", String(localized: "Quit"))
            }
        }
        .padding(.horizontal, inset)
        .frame(height: height)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.Colors.separator)
                .frame(height: Theme.Size.hairline)
        }
    }

    private func actionHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: metrics.spacing.xs) {
            KeyCapChip(text: key, style: .outline, scale: .compact)
            Text(label)
                .font(metrics.typography.compactKeyCap)
                .foregroundStyle(Theme.Colors.textTertiary)
                .lineLimit(1)
        }
    }
}

private struct AltTabThumbnailCard: View {
    @Environment(\.metrics) private var metrics
    let item: AltTabWindowItem
    let thumbnail: NSImage?
    let size: CGSize
    let selected: Bool
    let onHover: (Bool) -> Void
    let onTap: () -> Void
    let onClose: () -> Void

    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return Theme.Colors.cardFill
    }

    private var stroke: Color {
        if selected { return Color.accentColor }
        if hovered { return Theme.Colors.border }
        return Theme.Colors.cardStroke
    }

    var body: some View {
        VStack(spacing: metrics.spacing.xs) {
            header
            stage
        }
        .padding(metrics.spacing.sm)
        .frame(width: size.width, height: size.height)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .strokeBorder(stroke, lineWidth: selected ? 2 : Theme.Size.hairline)
        )
        .contentShape(RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous))
        .onHover { isHovered in
            hovered = isHovered
            onHover(isHovered)
        }
        .onTapGesture(perform: onTap)
    }

    private var header: some View {
        HStack(spacing: metrics.spacing.xs) {
            AltTabAppIcon(item: item, side: metrics.size.menuIcon)
            Text(item.displayTitle)
                .font(metrics.typography.rowTrailing)
                .foregroundStyle(item.isMinimized || item.isHidden ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: metrics.spacing.xxs)
            if item.isMinimized {
                Image(systemName: "minus.circle.fill")
                    .font(metrics.typography.compactKeyCap)
                    .foregroundStyle(Theme.Colors.textTertiary)
            } else if item.isHidden {
                Image(systemName: "eye.slash.fill")
                    .font(metrics.typography.compactKeyCap)
                    .foregroundStyle(Theme.Colors.textTertiary)
            } else if item.isFullScreen {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(metrics.typography.compactKeyCap)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            if hovered || selected {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: metrics.scaled(10), weight: .semibold))
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .frame(width: metrics.scaled(18), height: metrics.scaled(18))
                        .background(Circle().fill(Theme.Colors.controlSurface))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: metrics.size.menuIcon)
    }

    private var stage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: metrics.radius.thumbnail, style: .continuous)
                .fill(Theme.Colors.iconPlaceholder)
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: metrics.radius.thumbnail, style: .continuous))
            } else {
                AltTabAppIcon(item: item, side: metrics.scaled(48))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(item.isMinimized || item.isHidden ? 0.55 : 1)
    }
}

private struct AltTabTitleRow: View {
    @Environment(\.metrics) private var metrics
    let item: AltTabWindowItem
    let height: CGFloat
    let selected: Bool
    let onHover: (Bool) -> Void
    let onTap: () -> Void
    let onClose: () -> Void

    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var statusText: String {
        if item.isMinimized { return "\(item.appName) · \(String(localized: "Minimized"))" }
        if item.isHidden { return "\(item.appName) · \(String(localized: "Hidden"))" }
        return item.appName
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            AltTabAppIcon(item: item, side: metrics.size.resultRowIcon)
                .opacity(item.isMinimized || item.isHidden ? 0.55 : 1)
            Text(item.displayTitle)
                .font(metrics.typography.rowTitle)
                .foregroundStyle(item.isMinimized || item.isHidden ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: metrics.spacing.md)
            Text(statusText)
                .font(metrics.typography.rowTrailing)
                .foregroundStyle(Theme.Colors.textSecondary)
                .lineLimit(1)
            if hovered || selected {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: metrics.scaled(10), weight: .semibold))
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .frame(width: metrics.scaled(18), height: metrics.scaled(18))
                        .background(Circle().fill(Theme.Colors.controlSurface))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous))
        .onHover { isHovered in
            hovered = isHovered
            onHover(isHovered)
        }
        .onTapGesture(perform: onTap)
    }
}

private struct AltTabIconTile: View {
    @Environment(\.metrics) private var metrics
    let item: AltTabWindowItem
    let size: CGSize
    let selected: Bool
    let onHover: (Bool) -> Void
    let onTap: () -> Void

    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    var body: some View {
        VStack(spacing: metrics.spacing.xs) {
            AltTabAppIcon(item: item, side: metrics.scaled(56))
                .opacity(item.isMinimized || item.isHidden ? 0.55 : 1)
            Text(item.appName)
                .font(metrics.typography.compactKeyCap)
                .foregroundStyle(selected ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(metrics.spacing.sm)
        .frame(width: size.width, height: size.height)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.emojiCell, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.emojiCell, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: metrics.radius.emojiCell, style: .continuous))
        .onHover { isHovered in
            hovered = isHovered
            onHover(isHovered)
        }
        .onTapGesture(perform: onTap)
    }
}

private struct AltTabAppIcon: View {
    let item: AltTabWindowItem
    let side: CGFloat

    var body: some View {
        Group {
            if let iconURL = item.iconURL {
                EntryIconView(source: .file(stamp: item.iconStamp), fileURL: iconURL)
            } else {
                EntryIconView(source: .symbol("macwindow"))
            }
        }
        .frame(width: side, height: side)
    }
}
