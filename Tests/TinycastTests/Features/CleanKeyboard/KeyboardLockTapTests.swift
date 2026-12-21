import AppKit
import Carbon.HIToolbox
@preconcurrency import IOKit.hidsystem
import Synchronization
import Testing

@testable import Tinycast

@MainActor
@Suite
struct KeyboardLockTapTests {
    private final class Fixture: Sendable {
        struct Request: Equatable, Sendable {
            let location: CGEventTapLocation
            let placement: CGEventTapPlacement
            let options: CGEventTapOptions
            let mask: CGEventMask
        }

        private struct State: @unchecked Sendable {
            var requests: [Request] = []
            var enables: [Bool] = []
            var modifierReleases = 0
            var refuseNext = false
            var callback: CGEventTapCallBack?
            var userInfo: UnsafeMutableRawPointer?
        }

        private let state = Mutex(State())

        var installer: KeyboardLockTap.Installer {
            KeyboardLockTap.Installer(
                create: { [self] location, placement, options, mask, callback, userInfo in
                    let shouldRefuse = state.withLock { state in
                        state.requests.append(
                            Request(location: location, placement: placement, options: options, mask: mask))
                        if state.refuseNext {
                            state.refuseNext = false
                            return true
                        }
                        state.callback = callback
                        state.userInfo = userInfo
                        return false
                    }
                    guard !shouldRefuse else { return nil }
                    var context = CFMachPortContext()
                    return CFMachPortCreate(kCFAllocatorDefault, { _, _, _, _ in }, &context, nil)
                },
                enable: { [self] _, enabled in
                    state.withLock { $0.enables.append(enabled) }
                },
                postModifierRelease: { [self] in
                    state.withLock { $0.modifierReleases += 1 }
                })
        }

        var requests: [Request] { state.withLock { $0.requests } }
        var enables: [Bool] { state.withLock { $0.enables } }
        var modifierReleases: Int { state.withLock { $0.modifierReleases } }

        func refuseNext() {
            state.withLock { $0.refuseNext = true }
        }

        func send(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
            let (callback, userInfo) = state.withLock { ($0.callback, $0.userInfo) }
            guard let callback, let proxy = fakeProxy() else { return Unmanaged.passUnretained(event) }
            return callback(proxy, type, event, userInfo)
        }

        private func fakeProxy() -> CGEventTapProxy? {
            OpaquePointer(bitPattern: 1)
        }
    }

    @Test func failsSynchronouslyWhenTapCreationIsRefused() {
        let fixture = Fixture()
        fixture.refuseNext()
        let tap = KeyboardLockTap(installer: fixture.installer)

        #expect(!tap.install())
        #expect(!tap.isInstalled)
        #expect(fixture.modifierReleases == 0)
    }

    @Test func suppressesKeyboardEventsAndAllowsSyntheticModifierRelease() throws {
        let fixture = Fixture()
        let tap = KeyboardLockTap(installer: fixture.installer)
        #expect(tap.install())
        #expect(tap.isInstalled)
        #expect(fixture.modifierReleases == 1)

        let expectedMask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << UInt64(NX_SYSDEFINED))
        #expect(fixture.requests.first?.mask == expectedMask)

        let keyDown = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        let keyUp = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false))
        let flags = try #require(CGEvent(source: nil))
        flags.type = .flagsChanged

        #expect(fixture.send(.keyDown, event: keyDown) == nil)
        #expect(fixture.send(.keyUp, event: keyUp) == nil)
        #expect(fixture.send(.flagsChanged, event: flags) == nil)

        flags.setIntegerValueField(.eventSourceUserData, value: KeyboardLockTap.syntheticTag)
        #expect(fixture.send(.flagsChanged, event: flags) != nil)

        tap.stop()
        #expect(!tap.isInstalled)
    }

    @Test func suppressesAuxiliaryMediaKeysWhilePassingOtherSystemDefinedEvents() throws {
        let fixture = Fixture()
        let tap = KeyboardLockTap(installer: fixture.installer)
        #expect(tap.install())

        let mediaEvent = try #require(
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                data1: 0, data2: -1
            )?.cgEvent)
        let otherEvent = try #require(
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 7, data1: 0, data2: 0
            )?.cgEvent)

        let sysType = try #require(CGEventType(rawValue: UInt32(NX_SYSDEFINED)))
        #expect(fixture.send(sysType, event: mediaEvent) == nil)
        #expect(fixture.send(sysType, event: otherEvent) != nil)

        tap.stop()
    }

    @Test func reenablesTapAfterTimeoutDisable() throws {
        let fixture = Fixture()
        let tap = KeyboardLockTap(installer: fixture.installer)
        #expect(tap.install())

        let dummy = try #require(CGEvent(source: nil))
        _ = fixture.send(.tapDisabledByTimeout, event: dummy)
        _ = fixture.send(.tapDisabledByUserInput, event: dummy)
        #expect(fixture.enables.count >= 2)
        #expect(fixture.enables.allSatisfy { $0 })

        tap.stop()
    }
}
