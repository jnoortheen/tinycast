import AppKit
import SwiftUI

struct BrewSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MainAppLink.self) private var mainApp
    @Environment(\.openURL) private var openURL

    private var brewStatus: MainAppStatus.Brew { mainApp.status.brew }

    var body: some View {
        @Bindable var settings = settings
        return Form {
            Section {
                Toggle(isOn: $settings.brewEnabled) {
                    SettingsFeatureToggleLabel(
                        anchor: .brewBrew,
                        title: "Enable Brew",
                        subtitle: "Search, install, and manage Homebrew packages.")
                }
            }
            .settingsAnchor(.brewBrew)

            Group {
                homebrewSection
                FeatureCommandsSection(owner: .brew, anchor: .brewCommands)
            }
            .settingsEnabled(settings.brewEnabled)
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.brew)
        .onAppear { mainApp.send(.checkBrewStatus) }
        .onChange(of: settings.brewCustomPath) { _, _ in mainApp.send(.checkBrewStatus) }
    }

    private var homebrewSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: Theme.Spacing.sm) {
                    if settings.brewCustomPath != nil {
                        Button(
                            String(localized: "brew-use-automatic-path", defaultValue: "Automatic")
                        ) {
                            settings.brewCustomPath = nil
                        }
                    }
                    Button("Choose…", action: chooseBrewBinary)
                        .help("Select the brew executable on this Mac.")
                }
            } label: {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    SettingsRowTitle(.brewHomebrew, "Homebrew CLI")
                    binarySummary
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent {
                Button("Refresh") { mainApp.send(.refreshBrewCatalog) }
                    .disabled(brewStatus.isRefreshingCatalog)
                    .help("Downloads the latest Homebrew formula and cask index.")
            } label: {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    SettingsRowTitle(.brewHomebrew, "Package Catalog")
                    catalogSummary
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            SettingsSectionHeader(.brewHomebrew)
        } footer: {
            if brewStatus.binaryPath == nil {
                HStack(spacing: Theme.Spacing.xs) {
                    Text("Homebrew is required for Brew commands.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        if let url = URL(string: "https://brew.sh") { openURL(url) }
                    } label: {
                        Text(verbatim: "brew.sh")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
    }

    @ViewBuilder
    private var binarySummary: some View {
        if let path = brewStatus.binaryPath {
            Text(path)
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            Text("Not found")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var catalogSummary: some View {
        if brewStatus.isRefreshingCatalog {
            HStack(spacing: Theme.Spacing.xs) {
                ProgressView().controlSize(.mini)
                Text("Refreshing…")
            }
        } else if brewStatus.catalogCount > 0, let updatedAt = brewStatus.catalogFetchedAt {
            Text(
                "\(brewStatus.catalogCount.formatted()) packages · Updated \(updatedAt, format: .relative(presentation: .named))"
            )
            .monospacedDigit()
        } else if brewStatus.catalogCount > 0 {
            Text("\(brewStatus.catalogCount.formatted()) packages cached")
                .monospacedDigit()
        } else {
            Text("Loads automatically when Brew Search opens")
        }
    }

    private func chooseBrewBinary() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose the brew executable.")
        if let current = settings.brewCustomPath ?? brewStatus.binaryPath {
            panel.directoryURL = URL(filePath: current).deletingLastPathComponent()
        }
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.brewCustomPath = url.path
    }
}
