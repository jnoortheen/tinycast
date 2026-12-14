import AppKit
import SwiftUI

@MainActor
protocol CleanKeyboardHUDControlling {
    func show(
        session: CleanKeyboardSession,
        onExtend: @escaping () -> Void,
        onUnlock: @escaping () -> Void)
    func dismiss()
}

@MainActor
final class CleanKeyboardHUDController: CleanKeyboardHUDControlling {
    private let settings: AppSettings
    private let presenter: HUDPresenter

    init(settings: AppSettings) {
        self.settings = settings
        self.presenter = HUDPresenter(
            anchor: .edgeInset(Theme.Size.hudEdgeOffset),
            dwell: Theme.Duration.messageHUD,
            screen: { [settings] in settings.openOnCursorScreen ? .underCursor : .primary })
    }

    func show(
        session: CleanKeyboardSession,
        onExtend: @escaping () -> Void,
        onUnlock: @escaping () -> Void
    ) {
        presenter.show(
            CleanKeyboardHUDView(session: session, onExtend: onExtend, onUnlock: onUnlock)
                .environment(\.metrics, settings.interfaceSize.metrics),
            dwells: false,
            interactive: true)
    }

    func dismiss() {
        presenter.dismiss()
    }
}
