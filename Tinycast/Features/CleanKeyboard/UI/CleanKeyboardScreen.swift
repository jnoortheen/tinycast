import SwiftUI

struct CleanKeyboardScreen: PaletteScreen {
    enum Kind: Hashable {
        case unlock
        case extend
        case lock(duration: TimeInterval, isCustom: Bool)
    }

    struct Row: Identifiable, Equatable {
        let kind: Kind
        let title: String
        let subtitle: String
        let symbol: String
        let badge: String?
        let trailing: String
        let actionVerb: String

        var isUnlock: Bool {
            if case .unlock = kind { return true }
            return false
        }

        var id: String {
            switch kind {
            case .unlock: "unlock"
            case .extend: "extend"
            case .lock(let duration, let isCustom):
                isCustom ? "custom-\(Int(duration))" : "preset-\(Int(duration))"
            }
        }
    }

    let session: CleanKeyboardSession
    let coordinator: CleanKeyboardCoordinator
    let vm: PaletteState
    let openActions: () -> Void

    let rows: [Row]

    init(
        session: CleanKeyboardSession,
        coordinator: CleanKeyboardCoordinator,
        vm: PaletteState,
        openActions: @escaping () -> Void
    ) {
        self.session = session
        self.coordinator = coordinator
        self.vm = vm
        self.openActions = openActions

        let query = vm.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if session.state.isLocked {
            let activeRows = [
                Row(
                    kind: .unlock,
                    title: String(localized: "Unlock Keyboard Now"),
                    subtitle: String(localized: "Restore all keyboard input immediately"),
                    symbol: "lock.open.fill",
                    badge: nil,
                    trailing: session.formattedRemaining,
                    actionVerb: String(localized: "Unlock")),
                Row(
                    kind: .extend,
                    title: String(localized: "Add 15 Seconds"),
                    subtitle: String(localized: "Extend the current cleaning timer"),
                    symbol: "plus.circle.fill",
                    badge: nil,
                    trailing: "+0:15",
                    actionVerb: String(localized: "Add 15s"))
            ]
            if query.isEmpty {
                rows = activeRows
            } else {
                rows = activeRows.filter {
                    $0.title.localizedCaseInsensitiveContains(query)
                        || $0.subtitle.localizedCaseInsensitiveContains(query)
                }
            }
            return
        }

        let presetRows = CleanKeyboardDuration.presets.map { duration in
            Self.makeLockRow(
                duration: duration,
                isCustom: false,
                isLastUsed: Int(duration) == Int(session.lastDuration))
        }

        if query.isEmpty {
            rows = presetRows
        } else if let custom = CleanKeyboardDuration.parse(query) {
            let remainingPresets = presetRows.filter { row in
                if case .lock(let d, _) = row.kind { return Int(d) != Int(custom) }
                return true
            }
            let matchingPresets = remainingPresets.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.trailing.localizedCaseInsensitiveContains(query)
            }
            rows = [
                Self.makeLockRow(duration: custom, isCustom: true, isLastUsed: false)
            ] + matchingPresets
        } else {
            rows = presetRows.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.subtitle.localizedCaseInsensitiveContains(query)
                    || $0.trailing.localizedCaseInsensitiveContains(query)
            }
        }
    }

    private static func makeLockRow(
        duration: TimeInterval, isCustom: Bool, isLastUsed: Bool
    ) -> Row {
        let label = CleanKeyboardDuration.label(for: duration)
        return Row(
            kind: .lock(duration: duration, isCustom: isCustom),
            title: String(localized: "Lock for \(label)"),
            subtitle: isCustom
                ? String(localized: "Custom cleaning duration")
                : String(localized: "Block key presses while you wipe your keyboard"),
            symbol: "keyboard.fill",
            badge: isLastUsed ? String(localized: "Last used") : nil,
            trailing: CleanKeyboardDuration.countdown(duration),
            actionVerb: String(localized: "Lock Keyboard"))
    }

    var landingSelection: Int {
        guard !session.state.isLocked,
            vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let index = rows.firstIndex(where: { row in
                if case .lock(let duration, _) = row.kind {
                    return Int(duration) == Int(session.lastDuration)
                }
                return false
            })
        else { return 0 }
        return index
    }

    var primaryActionTitle: String {
        selectedRow(at: vm.selection)?.actionVerb ?? String(localized: "Lock Keyboard")
    }

    func hasPrimaryAction(at selection: Int) -> Bool {
        selectedRow(at: selection) != nil
    }

    func hasActions(at selection: Int) -> Bool {
        selectedRow(at: selection) != nil
    }

    private func selectedRow(at selection: Int) -> Row? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        guard let selected = selectedRow(at: selection) else { return nil }
        let items = rows.map { row in
            PopoverMenuItem(
                title: row.title,
                systemImage: row.symbol,
                shortcut: row.id == selected.id ? "↵" : nil
            ) {
                run(row.kind)
            }
        }
        return PopoverMenuContent(header: String(localized: "Clean Keyboard"), items: items)
    }

    func activate(at selection: Int) {
        guard let row = selectedRow(at: selection) else { return }
        run(row.kind)
    }

    func secondary(at selection: Int) -> Bool {
        false
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(
            CleanKeyboardView(
                session: session,
                rows: rows,
                selectedID: selectedRow(at: selection)?.id,
                scroll: scroll,
                onActivate: { row in
                    if let index = rows.firstIndex(of: row) { vm.selection = index }
                    run(row.kind)
                },
                onActions: { row in
                    if let index = rows.firstIndex(of: row) { vm.selection = index }
                    openActions()
                }))
    }

    private func run(_ kind: Kind) {
        switch kind {
        case .unlock:
            coordinator.unlock()
            vm.mode = .launcher
        case .extend:
            coordinator.extend()
        case .lock(let duration, _):
            coordinator.lock(for: duration)
        }
    }
}
