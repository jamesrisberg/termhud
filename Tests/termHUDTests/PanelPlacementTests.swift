import AppKit
import HUDKit
import XCTest
@testable import termHUD
import termHUDKit

@MainActor
final class PanelPlacementTests: XCTestCase {
    override func setUp() async throws { _ = NSApplication.shared }

    /// Let AppKit finish on its run loop before checking the exact destination.
    private func waitForFrame(_ frame: CGRect, panel: PanelController) {
        let earliest = Date().addingTimeInterval(HUDAnimation.revealDuration)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { Date() >= earliest && panel.window.frame == frame }
        }, object: nil)
        let result = XCTWaiter.wait(for: [settled], timeout: 5)
        XCTAssertEqual(result, .completed, "Expected \(frame), got \(panel.window.frame)")
    }

    func testDockShowKeepsTheFrameAssignedToClearBothToolbarArms() throws {
        let model = AppModel(settingsURL: nil)
        let session = FakeTerminalSession()
        let panel = PanelController(model: model, session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }
        let anchor = CGRect(x: 16, y: 760, width: 44, height: 44)
        let toolbar = CGRect(x: 8, y: 832, width: 600, height: 60)
        let assigned = HUDDockLayout.panelFrame(
            size: PanelController.size, anchor: anchor,
            dockFrames: [CGRect(x: 8, y: 200, width: 60, height: 692), toolbar], from: .left,
            in: CGRect(x: 0, y: 0, width: 1200, height: 900))
        panel.setFrame(assigned)
        panel.show(HUDPanelTransition(from: .left, anchor: anchor, reason: .hover))
        waitForFrame(assigned, panel: panel)
        XCTAssertEqual(panel.window.frame, assigned)
        XCTAssertFalse(panel.window.frame.intersects(toolbar))
        XCTAssertFalse(panel.lastShowTookFocus, "reason=hover must never take keyboard focus")
    }

    func testPlainShowDuringConcealmentKeepsTheLatestAssignedFrame() throws {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }
        panel.setFrame(CGRect(origin: CGPoint(x: 200, y: 200), size: PanelController.size))
        panel.show()
        waitForFrame(CGRect(origin: CGPoint(x: 200, y: 200), size: PanelController.size), panel: panel)
        panel.hide(HUDPanelTransition(to: .left))
        let latest = CGRect(origin: CGPoint(x: 360, y: 140), size: PanelController.size)
        panel.setFrame(latest)
        panel.show()
        waitForFrame(latest, panel: panel)
        XCTAssertTrue(panel.isShown)
        XCTAssertEqual(panel.window.frame, latest)
    }

    func testFocusPolicyTakesFocusExceptOnHoverAndReleasesSecureInputOnHide() {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }

        panel.show(HUDPanelTransition(reason: .hover))
        XCTAssertFalse(panel.lastShowTookFocus)
        XCTAssertEqual(session.startCount, 1)

        panel.hide()
        XCTAssertEqual(session.releaseSecureInputCount, 1)

        panel.show(HUDPanelTransition(reason: .summon))
        XCTAssertTrue(panel.lastShowTookFocus)
        XCTAssertTrue(panel.window.canBecomeKey)

        panel.hide()
        XCTAssertEqual(session.releaseSecureInputCount, 2)
    }

    func testKeepSessionOnHideControlsTerminationOnHide() throws {
        let model = AppModel(settingsURL: nil)
        let session = FakeTerminalSession()
        let panel = PanelController(model: model, session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }

        // Default keepSessionOnHide == true preserves the running shell.
        panel.show(HUDPanelTransition(reason: .hover))
        XCTAssertTrue(session.isRunning)
        panel.hide()
        XCTAssertTrue(session.isRunning)
        XCTAssertEqual(session.terminateCount, 0)

        // Turning keepSessionOnHide off terminates on hide and restarts on next show.
        try model.updateSettings(["keepSessionOnHide": "false"])
        panel.show(HUDPanelTransition(reason: .hover))
        panel.hide()
        XCTAssertFalse(session.isRunning)
        XCTAssertEqual(session.terminateCount, 1)

        panel.show(HUDPanelTransition(reason: .hover))
        XCTAssertTrue(session.isRunning)
        XCTAssertEqual(session.startCount, 2)
    }

    func testNewSessionAndRestartWhileKeyPreserveSecureInputMonitoring() throws {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }
        panel.isWindowKeyProvider = { true }

        panel.show(HUDPanelTransition(reason: .summon))
        session.lastSecureInputPanelKey = nil

        panel.newSession()
        XCTAssertEqual(session.lastSecureInputPanelKey, true, "newSession while panel is key must re-arm secure input monitoring")

        // Simulate shell exiting and restarting via Return while panel remains key.
        session.isRunning = false
        session.lastSecureInputPanelKey = nil
        let returnEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1.0,
            windowNumber: panel.window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        XCTAssertTrue(panel.handlePanelKeyDown(returnEvent))
        XCTAssertEqual(session.lastSecureInputPanelKey, true, "Return-to-restart while panel is key must re-arm secure input monitoring")
    }

    func testHoverThenFocusedShowCapturesPreviousApp() throws {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }
        let otherApp = try XCTUnwrap(NSWorkspace.shared.runningApplications.first {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.activationPolicy == .regular
        })
        panel.frontmostAppProvider = { otherApp }
        panel.isWindowKeyProvider = { false }

        // Hover show does not capture previousApp.
        panel.show(HUDPanelTransition(reason: .hover))
        XCTAssertNil(panel.previousApp)

        // Subsequent focused show while already shown must capture previousApp.
        panel.show(HUDPanelTransition(reason: .summon))
        XCTAssertEqual(panel.previousApp?.processIdentifier, otherApp.processIdentifier)
    }

    func testResignKeyClearsStalePreviousAppAndLastShowTookFocus() throws {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }
        let otherApp = try XCTUnwrap(NSWorkspace.shared.runningApplications.first {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.activationPolicy == .regular
        })
        panel.frontmostAppProvider = { otherApp }
        panel.isWindowKeyProvider = { false }

        panel.show(HUDPanelTransition(reason: .summon))
        XCTAssertEqual(panel.previousApp?.processIdentifier, otherApp.processIdentifier)
        XCTAssertTrue(panel.lastShowTookFocus)

        // User clicks away to App B -> panel resigns key.
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel.window))
        XCTAssertNil(panel.previousApp, "resignKey must clear stale previousApp so hiding later does not yank focus back")
        XCTAssertFalse(panel.lastShowTookFocus)
    }

    func testHiddenPanelGuardsBecomeKeyAndKeyDown() throws {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }

        // While hidden (e.g. during 0.18s conceal animation), windowDidBecomeKey must release secure input.
        let beforeRelease = session.releaseSecureInputCount
        panel.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: panel.window))
        XCTAssertEqual(session.releaseSecureInputCount, beforeRelease + 1)
        XCTAssertNotEqual(session.lastSecureInputPanelKey, true)

        // Key events while hidden must be ignored (no Escape hide, no Return restart).
        session.isRunning = false
        let returnEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 2.0,
            windowNumber: panel.window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        XCTAssertFalse(panel.handlePanelKeyDown(returnEvent))
        XCTAssertEqual(session.restartCount, 0)
    }

    func testRepeatedEscapeDoesNotTriggerDoubleEscapeHide() throws {
        let session = FakeTerminalSession()
        let panel = PanelController(model: AppModel(settingsURL: nil), session: session)
        defer { panel.hide(); panel.window.orderOut(nil) }
        panel.show(HUDPanelTransition(reason: .summon))

        let firstEsc = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 5.0,
            windowNumber: panel.window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        let repeatEsc = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 5.1,
            windowNumber: panel.window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: true, keyCode: 53
        ))
        XCTAssertFalse(panel.handlePanelKeyDown(firstEsc))
        XCTAssertFalse(panel.handlePanelKeyDown(repeatEsc))
        XCTAssertTrue(panel.isShown, "holding Escape (key repeat) must not trigger double-Escape hide")
    }

    func testSnapshotArgumentParsingRejectsMissingPath() {
        XCTAssertEqual(AppDelegate.parseSnapshotArguments(["termHUD"]), .none)
        XCTAssertEqual(AppDelegate.parseSnapshotArguments(["termHUD", "--snapshot"]), .missingPath)
        XCTAssertEqual(AppDelegate.parseSnapshotArguments(["termHUD", "--snapshot", "--snapshot-mode", "secure"]), .missingPath)
        XCTAssertEqual(
            AppDelegate.parseSnapshotArguments(["termHUD", "--snapshot", "/tmp/a.png"]),
            .render(path: "/tmp/a.png", secureMode: false)
        )
        XCTAssertEqual(
            AppDelegate.parseSnapshotArguments(["termHUD", "--snapshot", "/tmp/a.png", "--snapshot-mode", "secure"]),
            .render(path: "/tmp/a.png", secureMode: true)
        )
    }

    func testOutputRefreshCoalescerDeduplicatesPendingDispatches() {
        let coalescer = OutputRefreshCoalescer()
        XCTAssertTrue(coalescer.markPending())
        XCTAssertFalse(coalescer.markPending())
        XCTAssertFalse(coalescer.markPending())
        coalescer.consume()
        XCTAssertTrue(coalescer.markPending())
    }

    func testLiveSessionProcessTerminatedPreservesPanelKeyFlag() throws {
        final class NoopDriver: SecureEventInputDriver {
            func enableSecureInput() -> Bool { true }
            func disableSecureInput() -> Bool { true }
        }
        let model = AppModel(settingsURL: nil)
        let live = LiveTerminalSession(model: model, secureDriver: NoopDriver())
        live.updateSecureInput(panelIsKey: true)
        XCTAssertTrue(live.isPanelKey)

        // Shell exit must release any active secure input without forgetting that the panel is key.
        live.simulateProcessTerminatedForTesting(exitCode: 0)
        XCTAssertTrue(live.isPanelKey, "processTerminated must preserve isPanelKey while panel stays key")
        XCTAssertFalse(model.secureInputActive)
        live.releaseSecureInput()
        XCTAssertFalse(live.isPanelKey)
    }
}
