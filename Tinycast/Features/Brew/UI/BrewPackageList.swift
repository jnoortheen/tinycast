import SwiftUI

struct BrewPackageList: View {
    @Environment(\.metrics) private var metrics
    let title: String
    let packages: [BrewPackage]
    let selectedID: BrewPackage.ID?
    let scroll: ScrollIntent
    let onSelect: (BrewPackage) -> Void
    let onActivate: (BrewPackage) -> Void
    let onActions: (BrewPackage) -> Void

    private var firstRowSelected: Bool {
        selectedID != nil && selectedID == packages.first?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    SectionHeader(title: title, isFirst: true)
                    ForEach(packages) { package in
                        BrewPackageRow(package: package, selected: package.id == selectedID)
                            .selectionFrame(package.id == selectedID)
                            .contentShape(Rectangle())
                            .onTapGesture { onSelect(package) }
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    onSelect(package)
                                    onActivate(package)
                                }
                            )
                            .onRightClick { onActions(package) }
                    }
                }
                .padding(.horizontal, metrics.spacing.md)
                .padding(.top, metrics.spacing.xs)
                .padding(.bottom, metrics.spacing.md)
                .hideNativeScrollers()
                .scrollOriginAnchor()
            }
            .edgeDissolve()
            .thinScrollbar()
            .scrollFollowsSelection(
                scroll, row: selectedID, atOrigin: firstRowSelected, proxy: proxy)
        }
    }
}

private struct BrewPackageRow: View {
    @Environment(\.metrics) private var metrics
    let package: BrewPackage
    let selected: Bool
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var trailingStatus: (text: String, color: Color)? {
        if package.outdated {
            return (String(localized: "Outdated"), Theme.Colors.warning)
        }
        if package.isInstalled {
            return (package.installedVersion ?? String(localized: "Installed"), Theme.Colors.success)
        }
        guard !package.version.isEmpty else { return nil }
        return (package.version, Theme.Colors.textTertiary)
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            IconTile(
                symbol: package.kind.symbol,
                tint: package.isCask ? .blue : SettingsTab.brew.tint,
                extent: IconCache.appIconBody
            )
            .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)
            VStack(alignment: .leading, spacing: 1) {
                Text(package.name)
                    .font(metrics.typography.rowTitle)
                    .lineLimit(1)
                if let displayName = package.displayName {
                    Text(displayName)
                        .font(metrics.typography.keyCap)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: metrics.spacing.sm)
            if package.pinned {
                Image(systemName: "pin.fill")
                    .font(metrics.typography.keyCap)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .accessibilityLabel("Pinned")
            }
            if let trailingStatus {
                Text(trailingStatus.text)
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(trailingStatus.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
        )
        .armedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(package.title)
        .accessibilityValue(trailingStatus?.text ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
