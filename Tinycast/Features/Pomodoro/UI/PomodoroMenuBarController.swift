import AppKit
import SwiftUI

@MainActor
final class PomodoroMenuBarController: NSObject, NSMenuDelegate, PomodoroMenuBarControlling {
    private unowned let coordinator: PomodoroCoordinator
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var isOpen = false
    private var isRemoved = false

    init(coordinator: PomodoroCoordinator) {
        self.coordinator = coordinator
        super.init()
        status.autosaveName = "Pomodoro"
        menu.delegate = self
        menu.autoenablesItems = false
        status.menu = menu
        observe()
    }

    func remove() {
        isRemoved = true
        menu.cancelTracking()
        NSStatusBar.system.removeStatusItem(status)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
    }

    private func observe() {
        guard !isRemoved else { return }
        withObservationTracking {
            updateButton()
            if isOpen { rebuildMenu() }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func updateButton() {
        guard let button = status.button else { return }
        let state = coordinator.session.state
        let countdown = coordinator.session.formattedRemaining
        let symbolName = state.isPaused ? "pause.circle.fill" : state.phase.symbol
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        button.attributedTitle = NSAttributedString(
            string: countdown,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            ])
        let description =
            state.isPaused
            ? String(localized: "Pomodoro — Paused (\(state.phase.title)): \(countdown)")
            : String(localized: "Pomodoro — \(state.phase.title): \(countdown)")
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let state = coordinator.session.state
        let config = coordinator.configuration

        menu.addItem(headerItem())
        menu.addItem(.separator())

        if state.isRunning {
            menu.addItem(
                item(String(localized: "Pause"), systemImage: "pause.fill", action: #selector(pause)))
        } else if state.isPaused {
            menu.addItem(
                item(String(localized: "Resume"), systemImage: "play.fill", action: #selector(resume)))
        }

        let nextPhase = state.nextPhase(configuration: config)
        menu.addItem(
            item(
                String(localized: "Skip to \(nextPhase.title)"),
                systemImage: "forward.end.fill",
                action: #selector(skip)))
        menu.addItem(
            item(
                String(localized: "Reset Timer"),
                systemImage: "arrow.counterclockwise",
                action: #selector(reset)))

        menu.addItem(.separator())
        menu.addItem(
            item(
                String(localized: "Open Pomodoro Timer"),
                systemImage: "timer",
                action: #selector(openTimer)))
        menu.addItem(
            item(
                String(localized: "Pomodoro Settings…"),
                systemImage: "gearshape",
                action: #selector(openSettings)))
    }

    private func headerItem() -> NSMenuItem {
        let host = NSHostingView(
            rootView: PomodoroMenuHeaderView(
                session: coordinator.session,
                configuration: coordinator.configuration
            ).motionScope())
        host.frame.size = host.fittingSize
        let item = NSMenuItem()
        item.view = host
        return item
    }

    private func item(_ title: String, systemImage: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
        return item
    }

    @objc private func pause() {
        coordinator.pause()
    }

    @objc private func resume() {
        coordinator.resume()
    }

    @objc private func skip() {
        coordinator.skip()
    }

    @objc private func reset() {
        coordinator.reset()
    }

    @objc private func openTimer() {
        coordinator.show()
    }

    @objc private func openSettings() {
        coordinator.openSettings()
    }
}
