import AppKit

@MainActor
@Observable
final class AltTabSession {
    private(set) var items: [AltTabWindowItem] = []
    var selectedIndex = 0
    private(set) var thumbnails: [UInt32: NSImage] = [:]
    var style: AltTabAppearanceStyle = .thumbnails
    var layout: AltTabLayout?
    private(set) var isShowing = false
    private(set) var triggerKind: AltTabTriggerKind = .allWindows

    /// Live AX handles stay unobserved and are dropped as soon as the session resets.
    @ObservationIgnored private var elements: [Int: WindowSwitchSweep.Element] = [:]
    @ObservationIgnored private var terminationToken: NotificationToken?
    @ObservationIgnored private(set) var hoverHighlightArmed = false
    @ObservationIgnored private var hoverAnchor: CGPoint = .zero
    @ObservationIgnored var onWindowsRemoved: ((_ firstRemovedIndex: Int, _ remainingCount: Int) -> Void)?

    func present(
        items: [AltTabWindowItem],
        elements: [Int: WindowSwitchSweep.Element],
        thumbnails: [UInt32: NSImage],
        style: AltTabAppearanceStyle,
        layout: AltTabLayout,
        triggerKind: AltTabTriggerKind
    ) {
        self.items = items
        self.elements = elements
        self.thumbnails = thumbnails
        self.style = style
        self.layout = layout
        self.triggerKind = triggerKind
        observeTerminations()
    }

    func setThumbnail(_ image: NSImage, for windowID: UInt32) {
        thumbnails[windowID] = image
    }

    func setShowing(_ showing: Bool) {
        isShowing = showing
    }

    func item(at index: Int) -> AltTabWindowItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    func element(for handle: Int) -> WindowSwitchSweep.Element? {
        elements[handle]
    }

    func markMinimized(handle: Int) {
        guard let index = items.firstIndex(where: { $0.handle == handle }) else { return }
        items[index].isMinimized = true
    }

    func markHidden(pid: pid_t) {
        for index in items.indices where items[index].pid == pid {
            items[index].isHidden = true
        }
    }

    func removeItem(handle: Int) -> (removedIndex: Int, remainingCount: Int)? {
        guard let index = items.firstIndex(where: { $0.handle == handle }) else { return nil }
        elements[handle] = nil
        items.remove(at: index)
        return (index, items.count)
    }

    func removeWindows(of pid: pid_t) {
        guard let firstIndex = items.firstIndex(where: { $0.pid == pid }) else { return }
        let removedHandles = items.filter { $0.pid == pid }.map(\.handle)
        for handle in removedHandles {
            elements[handle] = nil
        }
        items.removeAll { $0.pid == pid }
        onWindowsRemoved?(firstIndex, items.count)
    }

    func disarmHoverHighlight(pointerAt location: CGPoint) {
        hoverAnchor = location
        hoverHighlightArmed = false
    }

    func notePointerMoved(to location: CGPoint) {
        guard !hoverHighlightArmed, HoverArming.isDeliberate(location, from: hoverAnchor) else {
            return
        }
        hoverHighlightArmed = true
    }

    func shouldSelectOnHover(pointerAt location: CGPoint) -> Bool {
        notePointerMoved(to: location)
        return hoverHighlightArmed
    }

    func reset() {
        terminationToken = nil
        isShowing = false
        hoverHighlightArmed = false
        hoverAnchor = .zero
        items = []
        selectedIndex = 0
        thumbnails = [:]
        layout = nil
        elements = [:]
    }

    private func observeTerminations() {
        guard terminationToken == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            Task { @MainActor [weak self] in
                guard let self, let pid else { return }
                self.removeWindows(of: pid)
            }
        }
        terminationToken = NotificationToken(token, center: center)
    }
}
