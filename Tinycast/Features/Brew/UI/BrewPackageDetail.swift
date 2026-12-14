import SwiftUI

struct BrewPackageDetail: View {
    @Environment(\.metrics) private var metrics
    let package: BrewPackage?
    let appURL: URL?

    private struct InfoRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    var body: some View {
        if let package {
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                    header(package)
                    if let desc = package.desc {
                        Text(desc)
                            .font(metrics.typography.rowTitle)
                            .foregroundStyle(Theme.Colors.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    informationSection(package)
                    if !package.dependencies.isEmpty {
                        blockSection(
                            title: String(localized: "Dependencies"),
                            body: package.dependencies.joined(separator: ", "))
                    }
                    if let caveats = package.caveats {
                        blockSection(title: String(localized: "Caveats"), body: caveats)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(metrics.spacing.xl)
            }
            .id(package.id)
            .edgeDissolve()
            .thinScrollbar()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear
        }
    }

    private func header(_ package: BrewPackage) -> some View {
        HStack(alignment: .center, spacing: metrics.spacing.lg) {
            IconTile(
                symbol: package.kind.symbol,
                tint: package.isCask ? .blue : SettingsTab.brew.tint,
                extent: IconCache.appIconBody
            )
            .frame(width: metrics.size.dialogIcon, height: metrics.size.dialogIcon)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                HStack(spacing: metrics.spacing.sm) {
                    Text(package.title)
                        .font(metrics.typography.panelTitle)
                        .lineLimit(1)
                    badge(package.kind.title, color: Theme.Colors.textSecondary)
                    if package.outdated {
                        badge(String(localized: "Outdated"), color: Theme.Colors.warning)
                    } else if package.isInstalled {
                        badge(String(localized: "Installed"), color: Theme.Colors.success)
                    }
                    if package.pinned {
                        badge(String(localized: "Pinned"), color: Theme.Colors.textSecondary)
                    }
                    if package.deprecated {
                        badge(String(localized: "Deprecated"), color: Theme.Colors.warning)
                    }
                    if package.disabled {
                        badge(String(localized: "Disabled"), color: Theme.Colors.destructive)
                    }
                }
                Text(package.fullName)
                    .font(metrics.typography.keyCap.monospaced())
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(metrics.typography.compactKeyCap)
            .foregroundStyle(color)
            .padding(.horizontal, metrics.spacing.sm)
            .padding(.vertical, metrics.spacing.xxs)
            .background(
                RoundedRectangle(cornerRadius: metrics.radius.keyCap, style: .continuous)
                    .fill(Theme.Colors.controlSurface)
            )
    }

    private func informationSection(_ package: BrewPackage) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            Text("Information")
                .font(metrics.typography.sectionHeader)
                .foregroundStyle(Theme.Colors.textSecondary)
            VStack(spacing: 0) {
                let rows = infoRows(package)
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    HStack(spacing: metrics.spacing.sm) {
                        Text(row.label).foregroundStyle(Theme.Colors.textSecondary)
                        Spacer(minLength: metrics.spacing.lg)
                        Text(row.value)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(metrics.typography.keyCap)
                    .padding(.vertical, metrics.spacing.xs)
                }
            }
        }
    }

    private func blockSection(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            Text(title)
                .font(metrics.typography.sectionHeader)
                .foregroundStyle(Theme.Colors.textSecondary)
            Text(body)
                .font(metrics.typography.keyCap.monospaced())
                .foregroundStyle(Theme.Colors.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(metrics.spacing.md)
                .background(
                    RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                        .fill(Theme.Colors.cardFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                        .strokeBorder(Theme.Colors.cardStroke, lineWidth: Theme.Size.hairline)
                )
        }
    }

    private func infoRows(_ package: BrewPackage) -> [InfoRow] {
        var rows: [InfoRow] = []
        if let installed = package.installedVersion {
            let versionText =
                package.outdated && !package.version.isEmpty
                ? "\(installed) → \(package.version)" : installed
            rows.append(InfoRow(label: String(localized: "Installed"), value: versionText))
        } else if !package.version.isEmpty {
            rows.append(InfoRow(label: String(localized: "Version"), value: package.version))
        }
        rows.append(InfoRow(label: String(localized: "Tap"), value: package.tap))
        if let license = package.license {
            rows.append(InfoRow(label: String(localized: "License"), value: license))
        }
        if package.kegOnly {
            rows.append(
                InfoRow(label: String(localized: "Keg-Only"), value: String(localized: "Yes")))
        }
        if let appURL {
            rows.append(InfoRow(label: String(localized: "Application"), value: appURL.path))
        }
        if let homepage = package.homepage {
            rows.append(InfoRow(label: String(localized: "Homepage"), value: homepage.absoluteString))
        }
        rows.append(
            InfoRow(
                label: String(localized: "Command"),
                value: BrewCommandLine.installCommand(for: package)))
        return rows
    }
}
