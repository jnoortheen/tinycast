import SwiftUI

struct BrewScreen: PaletteScreen {
    enum Kind {
        case search
        case installed
        case outdated
    }

    let kind: Kind
    let session: BrewSession
    let core: AppCore
    let vm: PaletteState
    let openActions: () -> Void

    private var metrics: InterfaceMetrics { core.settings.interfaceSize.metrics }
    private var coordinator: BrewCoordinator { core.brewCoordinator }

    var rows: [BrewPackage] {
        switch kind {
        case .search:
            return session.searchResults
        case .installed:
            return session.installedPackages(matching: vm.query, filter: vm.brewInstalledFilter)
        case .outdated:
            return session.outdatedPackages(matching: vm.query)
        }
    }

    private var isUnavailable: Bool {
        session.availability == .unavailable
    }

    var actsWithoutRows: Bool {
        isUnavailable || (kind == .outdated && !session.outdatedPackages.isEmpty)
    }

    var primaryActionTitle: String {
        if isUnavailable { return String(localized: "Install Homebrew") }
        guard let package = selectedPackage(at: vm.selection) else {
            return kind == .outdated ? String(localized: "Upgrade All") : String(localized: "Install")
        }
        if package.outdated { return String(localized: "Upgrade") }
        if package.isInstalled {
            if coordinator.installedAppURL(for: package) != nil {
                return String(localized: "Open Application")
            }
            if package.homepage != nil { return String(localized: "Open Homepage") }
            return String(localized: "Reinstall")
        }
        return String(localized: "Install")
    }

    func hasPrimaryAction(at selection: Int) -> Bool {
        isUnavailable || selectedPackage(at: selection) != nil
    }

    func hasActions(at selection: Int) -> Bool {
        !isUnavailable && selectedPackage(at: selection) != nil
    }

    private func selectedPackage(at selection: Int) -> BrewPackage? {
        let rows = rows
        guard rows.indices.contains(selection) else { return nil }
        return session.resolvedPackage(rows[selection])
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        guard let package = selectedPackage(at: selection) else { return nil }
        return BrewActionsMenu.content(
            package: package, kind: kind, hasOutdated: !session.outdatedPackages.isEmpty,
            coordinator: coordinator)
    }

    func activate(at selection: Int) {
        if isUnavailable {
            coordinator.openHomebrewWebsite()
            return
        }
        guard let package = selectedPackage(at: selection) else { return }
        if package.outdated {
            coordinator.upgrade(package)
        } else if package.isInstalled {
            if coordinator.installedAppURL(for: package) != nil {
                coordinator.openApp(package)
            } else if package.homepage != nil {
                coordinator.openHomepage(package)
            } else {
                coordinator.reinstall(package)
            }
        } else {
            coordinator.install(package)
        }
    }

    func secondary(at selection: Int) -> Bool {
        if kind == .outdated, !session.outdatedPackages.isEmpty {
            coordinator.runUpgradeAll()
            return true
        }
        guard let package = selectedPackage(at: selection) else { return false }
        if package.isInstalled, !package.outdated, coordinator.installedAppURL(for: package) == nil,
            package.homepage != nil
        {
            coordinator.copyInstallCommand(package)
            return true
        }
        if package.homepage != nil {
            coordinator.openHomepage(package)
            return true
        }
        coordinator.copyInstallCommand(package)
        return true
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        switch shortcut {
        case .restart:
            coordinator.refreshActiveScreen()
            return true
        case .settings:
            coordinator.openSettings()
            return true
        default:
            break
        }
        guard let package = selectedPackage(at: selection) else { return false }
        switch shortcut {
        case .copyName:
            coordinator.copyName(package)
        case .copyFile:
            coordinator.copyInstallCommand(package)
        case .openInApp:
            if coordinator.installedAppURL(for: package) != nil {
                coordinator.openApp(package)
            } else if package.homepage != nil {
                coordinator.openHomepage(package)
            } else {
                return false
            }
        case .showInFinder:
            guard coordinator.installedAppURL(for: package) != nil
                || coordinator.installDirectoryURL(for: package) != nil
            else { return false }
            coordinator.revealInFinder(package)
        case .delete:
            guard package.isInstalled else { return false }
            coordinator.uninstall(package)
        case .pin:
            guard package.isInstalled, !package.isCask else { return false }
            coordinator.togglePin(package)
        default:
            return false
        }
        return true
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(content(selection: selection, scroll: scroll))
    }

    @ViewBuilder
    private func content(selection: Int, scroll: ScrollIntent) -> some View {
        let rows = rows
        let selected = selectedPackage(at: selection)
        Group {
            if isUnavailable, rows.isEmpty {
                EmptyResults(
                    text: String(localized: "Homebrew is not installed"),
                    detail: String(
                        localized: """
                            Install Homebrew from brew.sh, or choose a custom brew path in \
                            Settings ▸ Brew.
                            """),
                    systemImage: SettingsTab.brew.systemImage)
            } else if rows.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    BrewPackageList(
                        title: sectionTitle(count: rows.count),
                        packages: rows,
                        selectedID: selected?.id,
                        scroll: scroll,
                        onSelect: { package in
                            if let index = rows.firstIndex(where: { $0.id == package.id }) {
                                vm.selection = index
                            }
                        },
                        onActivate: { package in
                            if let index = rows.firstIndex(where: { $0.id == package.id }) {
                                activate(at: index)
                            }
                        },
                        onActions: { package in
                            if let index = rows.firstIndex(where: { $0.id == package.id }) {
                                vm.selection = index
                            }
                            openActions()
                        }
                    )
                    .frame(width: metrics.size.clipboardListWidth)
                    Rectangle()
                        .fill(Theme.Colors.separator)
                        .frame(width: Theme.Size.hairline)
                    BrewPackageDetail(
                        package: selected,
                        appURL: selected.flatMap(coordinator.installedAppURL(for:)))
                }
            }
        }
        .onChange(of: selected?.id) { _, _ in
            if let selected { session.loadDetailIfNeeded(for: selected) }
        }
        .onAppear {
            if let selected { session.loadDetailIfNeeded(for: selected) }
        }
    }

    private func sectionTitle(count: Int) -> String {
        switch kind {
        case .search:
            let trimmed = vm.query.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? String(localized: "Packages (\(count))")
                : String(localized: "Results (\(count))")
        case .installed:
            return String(localized: "Installed (\(count))")
        case .outdated:
            return String(localized: "Outdated (\(count))")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch kind {
        case .search:
            if session.catalogState == .loading && session.installed.isEmpty {
                EmptyResults(
                    text: String(localized: "Loading Homebrew catalog…"),
                    systemImage: SettingsTab.brew.systemImage)
            } else if case .failed(let message) = session.catalogState, session.installed.isEmpty {
                EmptyResults(
                    text: String(localized: "Couldn’t load Homebrew catalog"),
                    detail: message,
                    systemImage: "exclamationmark.triangle")
            } else {
                EmptyResults(text: vm.brewSearchFilter.emptyMessage)
            }
        case .installed:
            if session.installedState == .loading {
                EmptyResults(
                    text: String(localized: "Loading installed packages…"),
                    systemImage: SettingsTab.brew.systemImage)
            } else if case .failed(let message) = session.installedState {
                EmptyResults(
                    text: String(localized: "Couldn’t read installed packages"),
                    detail: message,
                    systemImage: "exclamationmark.triangle")
            } else if vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EmptyResults(
                    text: vm.brewInstalledFilter == .all
                        ? String(localized: "No Homebrew packages installed")
                        : vm.brewInstalledFilter.emptyMessage)
            } else {
                EmptyResults(text: vm.brewInstalledFilter.emptyMessage)
            }
        case .outdated:
            if session.outdatedState == .loading {
                EmptyResults(
                    text: String(localized: "Checking for outdated packages…"),
                    systemImage: SettingsTab.brew.systemImage)
            } else if case .failed(let message) = session.outdatedState {
                EmptyResults(
                    text: String(localized: "Couldn’t check outdated packages"),
                    detail: message,
                    systemImage: "exclamationmark.triangle")
            } else if vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EmptyResults(
                    text: String(localized: "All packages are up to date"),
                    systemImage: "checkmark.circle")
            } else {
                EmptyResults(text: String(localized: "No matching outdated packages"))
            }
        }
    }
}

@MainActor
enum BrewActionsMenu {
    static func content(
        package: BrewPackage, kind: BrewScreen.Kind, hasOutdated: Bool, coordinator: BrewCoordinator
    ) -> PopoverMenuContent {
        var items: [PopoverMenuItem] = []

        if package.outdated {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Upgrade"), systemImage: "arrow.up.circle",
                    shortcut: "↵"
                ) { coordinator.upgrade(package) })
        }

        if kind == .outdated, hasOutdated {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Upgrade All"), systemImage: "arrow.up.circle.fill",
                    shortcut: "⌘↵"
                ) { coordinator.runUpgradeAll() })
        }

        if !package.isInstalled {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Install"), systemImage: "arrow.down.circle",
                    shortcut: "↵"
                ) { coordinator.install(package) })
        }

        let hasApp = coordinator.installedAppURL(for: package) != nil
        let primaryIsApp = package.isInstalled && !package.outdated && hasApp
        let primaryIsHomepage =
            package.isInstalled && !package.outdated && !hasApp && package.homepage != nil

        if hasApp {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Open Application"), systemImage: "app",
                    shortcut: primaryIsApp ? "↵" : "⌘O"
                ) { coordinator.openApp(package) })
        }

        if package.homepage != nil {
            let shortcut =
                if primaryIsHomepage {
                    "↵"
                } else if kind != .outdated && (!package.isInstalled || package.outdated) {
                    "⌘↵"
                } else {
                    "⌘O"
                }
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Open Homepage"), systemImage: "globe",
                    shortcut: shortcut
                ) { coordinator.openHomepage(package) })
        }

        if coordinator.installedAppURL(for: package) != nil
            || coordinator.installDirectoryURL(for: package) != nil
        {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Show in Finder"), systemImage: "folder",
                    shortcut: "⌘F"
                ) { coordinator.revealInFinder(package) })
        }

        if package.isInstalled {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Reinstall"), systemImage: "arrow.clockwise",
                    startsSection: true
                ) { coordinator.reinstall(package) })
            if !package.isCask {
                items.append(
                    PopoverMenuItem(
                        title: package.pinned ? String(localized: "Unpin") : String(localized: "Pin"),
                        systemImage: package.pinned ? "pin.slash" : "pin",
                        shortcut: "⌘."
                    ) { coordinator.togglePin(package) })
            }
        }

        let copyInstallShortcut = primaryIsHomepage ? "⌘↵" : "⇧⌘C"
        items.append(
            PopoverMenuItem(
                title: String(localized: "Copy Package Name"), systemImage: "doc.on.clipboard",
                startsSection: true, shortcut: "⌥⌘C"
            ) { coordinator.copyName(package) })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Copy Install Command"), systemImage: "terminal",
                shortcut: copyInstallShortcut
            ) { coordinator.copyInstallCommand(package) })

        items.append(
            PopoverMenuItem(
                title: String(localized: "Refresh"), systemImage: "arrow.clockwise",
                startsSection: true, shortcut: "⌘R"
            ) { coordinator.refreshActiveScreen() })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Update Homebrew"),
                systemImage: "arrow.trianglehead.2.counterclockwise.rotate.90"
            ) { coordinator.runUpdate() })

        if package.isInstalled {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Uninstall"), systemImage: "trash",
                    startsSection: true, shortcut: "⌃X", isDestructive: true
                ) { coordinator.uninstall(package) })
        }

        return PopoverMenuContent(header: package.title, items: items)
    }
}
