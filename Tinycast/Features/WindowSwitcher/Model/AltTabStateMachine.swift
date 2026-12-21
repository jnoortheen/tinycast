import Foundation

enum AltTabTriggerModifier: Equatable, Hashable, Sendable {
    case option
    case command
}

enum AltTabActionKey: Equatable, Sendable {
    case close
    case minimize
    case hide
    case quit
}

enum AltTabInput: Equatable, Sendable {
    case triggerPressed(kind: AltTabTriggerKind, modifier: AltTabTriggerModifier, backwards: Bool)
    case showDelayElapsed(sessionID: Int)
    case step(AltTabDirection)
    case actionKey(AltTabActionKey)
    case confirm
    case selectIndex(Int, commit: Bool)
    case modifierReleased(AltTabTriggerModifier)
    case cancel
    case windowsLoaded(sessionID: Int, count: Int, backwards: Bool, frontmostIsFirst: Bool = true)
    case windowRemoved(at: Int, remainingCount: Int)
}

enum AltTabEffect: Equatable, Sendable {
    case startSession(sessionID: Int, kind: AltTabTriggerKind, backwards: Bool, delayMs: Int)
    case presentOverlay
    case updateSelection(Int)
    case commitSelection(Int)
    case performAction(AltTabActionKey, index: Int)
    case dismiss
}

struct AltTabStateMachine: Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case pendingShow(sessionID: Int, trigger: AltTabTriggerKind, modifier: AltTabTriggerModifier)
        case visible(sessionID: Int, trigger: AltTabTriggerKind, modifier: AltTabTriggerModifier)

        var sessionID: Int? {
            switch self {
            case .idle: nil
            case .pendingShow(let id, _, _), .visible(let id, _, _): id
            }
        }

        var trigger: AltTabTriggerKind? {
            switch self {
            case .idle: nil
            case .pendingShow(_, let trigger, _), .visible(_, let trigger, _): trigger
            }
        }

        var modifier: AltTabTriggerModifier? {
            switch self {
            case .idle: nil
            case .pendingShow(_, _, let modifier), .visible(_, _, let modifier): modifier
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var selectedIndex = 0
    private(set) var itemCount = 0
    var columns = 1
    var showDelayMs = 100
    private var nextSessionID = 0

    var isActive: Bool { phase != .idle }

    var isVisible: Bool {
        if case .visible = phase { return true }
        return false
    }

    mutating func handle(_ input: AltTabInput) -> [AltTabEffect] {
        switch input {
        case .triggerPressed(let kind, let modifier, let backwards):
            if let activeTrigger = phase.trigger, activeTrigger == kind {
                guard itemCount > 0 else { return [] }
                selectedIndex = AltTabGridGeometry.step(
                    from: selectedIndex, direction: backwards ? .previous : .next,
                    count: itemCount, columns: columns)
                return [.updateSelection(selectedIndex)]
            }
            nextSessionID += 1
            let sessionID = nextSessionID
            selectedIndex = 0
            itemCount = 0
            phase = .pendingShow(sessionID: sessionID, trigger: kind, modifier: modifier)
            return [.startSession(sessionID: sessionID, kind: kind, backwards: backwards, delayMs: showDelayMs)]

        case .windowsLoaded(let sessionID, let count, let backwards, let frontmostIsFirst):
            guard case .pendingShow(let currentID, let trigger, let modifier) = phase,
                currentID == sessionID
            else { return [] }
            guard count > 0 else {
                resetToIdle()
                return [.dismiss]
            }
            itemCount = count
            if count == 1 {
                selectedIndex = 0
            } else if backwards {
                selectedIndex = count - 1
            } else {
                selectedIndex = frontmostIsFirst ? 1 : 0
            }
            if showDelayMs <= 0 {
                phase = .visible(sessionID: sessionID, trigger: trigger, modifier: modifier)
                return [.updateSelection(selectedIndex), .presentOverlay]
            }
            return [.updateSelection(selectedIndex)]

        case .showDelayElapsed(let sessionID):
            guard case .pendingShow(let currentID, let trigger, let modifier) = phase,
                currentID == sessionID, itemCount > 0
            else { return [] }
            phase = .visible(sessionID: sessionID, trigger: trigger, modifier: modifier)
            return [.presentOverlay]

        case .step(let direction):
            guard isActive, itemCount > 0 else { return [] }
            selectedIndex = AltTabGridGeometry.step(
                from: selectedIndex, direction: direction, count: itemCount, columns: columns)
            return [.updateSelection(selectedIndex)]

        case .selectIndex(let index, let commit):
            guard isActive, itemCount > 0 else { return [] }
            let clamped = min(max(index, 0), itemCount - 1)
            selectedIndex = clamped
            guard commit else { return [.updateSelection(clamped)] }
            resetToIdle()
            return [.commitSelection(clamped), .dismiss]

        case .confirm:
            guard isActive, itemCount > 0 else { return [] }
            let chosen = selectedIndex
            resetToIdle()
            return [.commitSelection(chosen), .dismiss]

        case .modifierReleased(let released):
            guard let activeModifier = phase.modifier, activeModifier == released else { return [] }
            guard itemCount > 0 else {
                resetToIdle()
                return [.dismiss]
            }
            let chosen = selectedIndex
            resetToIdle()
            return [.commitSelection(chosen), .dismiss]

        case .actionKey(let action):
            guard isActive, itemCount > 0 else { return [] }
            return [.performAction(action, index: selectedIndex)]

        case .windowRemoved(let removedIndex, let remainingCount):
            guard isActive else { return [] }
            guard remainingCount > 0 else {
                resetToIdle()
                return [.dismiss]
            }
            itemCount = remainingCount
            if selectedIndex > removedIndex {
                selectedIndex -= 1
            } else if selectedIndex >= remainingCount {
                selectedIndex = remainingCount - 1
            }
            return [.updateSelection(selectedIndex)]

        case .cancel:
            guard isActive else { return [] }
            resetToIdle()
            return [.dismiss]
        }
    }

    private mutating func resetToIdle() {
        phase = .idle
        selectedIndex = 0
        itemCount = 0
    }
}
