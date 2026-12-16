import AppKit
import Foundation
import HUDKit
import XCTest
@testable import termHUD
import termHUDKit

@MainActor
final class FakeTerminalSession: TerminalSessionControlling {
    let terminalNSView: NSView = NSView(frame: CGRect(x: 0, y: 0, width: 640, height: 340))
    var isRunning = false
    var isComposingIME = false
    var currentDirectory = "/tmp/termhud-test-cwd"
    var shellForeground = true
    var startCount = 0
    var restartCount = 0
    var terminateCount = 0
    var releaseSecureInputCount = 0
    var lastSecureInputPanelKey: Bool?
    var appliedSettings: [AppSettings] = []
    var sentPayloads: [[UInt8]] = []

    var onStateChange: (() -> Void)?
    var onInstallTerminalView: ((NSView) -> Void)?

    func ensureStarted() {
        if !isRunning {
            isRunning = true
            startCount += 1
        }
    }

    func restartSession() {
        isRunning = true
        restartCount += 1
    }

    func terminateSession() {
        isRunning = false
        terminateCount += 1
    }

    func apply(settings: AppSettings) {
        appliedSettings.append(settings)
    }

    func isShellForeground() -> Bool {
        shellForeground
    }

    func sendBytes(_ bytes: [UInt8]) {
        sentPayloads.append(bytes)
    }

    func handleKeyActivity() {}

    func restartIfExited() -> Bool {
        guard !isRunning else { return false }
        restartSession()
        return true
    }

    func updateSecureInput(panelIsKey: Bool) {
        lastSecureInputPanelKey = panelIsKey
    }

    func releaseSecureInput() {
        releaseSecureInputCount += 1
        lastSecureInputPanelKey = false
    }

    func loadSnapshotDemo(secureInput: Bool) {}
}

@MainActor
final class FakeTerminalOpener: TerminalAppOpening {
    var opened: [(path: String, preferredApp: String?)] = []
    var appNameToReturn = "Terminal"

    func openDirectory(_ path: String, preferredApp: String?) throws -> String {
        opened.append((path, preferredApp))
        return preferredApp ?? appNameToReturn
    }
}

@MainActor
final class ControlHostTests: XCTestCase {
    private var model: AppModel!
    private var session: FakeTerminalSession!
    private var panel: PanelController!
    private var opener: FakeTerminalOpener!
    private var host: ControlHost!

    override func setUp() async throws {
        _ = NSApplication.shared
        model = AppModel(settingsURL: nil, initialDirectory: "/tmp/termhud-test-cwd")
        session = FakeTerminalSession()
        panel = PanelController(model: model, session: session)
        opener = FakeTerminalOpener()
        // Never started: the router is driven directly, so no socket is created.
        host = ControlHost(
            model: model,
            panel: panel,
            terminalOpener: opener,
            socketPath: NSTemporaryDirectory() + "unused-\(UUID().uuidString).sock"
        )
    }

    override func tearDown() async throws {
        panel.hide()
        panel.window.orderOut(nil)
    }

    private func call(_ verb: String, _ args: [String: String] = [:]) -> [String: Any] {
        var out: [String: Any] = [:]
        host.router.handle(verb, args: args) { out = $0 }
        return out
    }

    func testHello() {
        let hello = call("hello")
        XCTAssertEqual(hello["ok"] as? Bool, true)
        XCTAssertEqual(hello["hudkit"] as? String, HUDKit.version)
        XCTAssertEqual(hello["app"] as? String, "xyz.machud.termhud")
    }

    func testRunExecutesWhenShellIsForeground() {
        session.shellForeground = true
        let reply = call("action", ["name": "run", "text": "pwd"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(reply["executed"] as? Bool, true)
        XCTAssertEqual(reply["shellForeground"] as? Bool, true)
        XCTAssertEqual(reply["visible"] as? Bool, true)
        XCTAssertTrue(panel.isShown)
        XCTAssertEqual(session.sentPayloads.count, 1)
        XCTAssertEqual(String(decoding: session.sentPayloads[0], as: UTF8.self), "\u{05}\u{15}pwd\r")
    }

    func testRunTypesWithoutReturnWhenShellIsNotForeground() {
        session.shellForeground = false
        let reply = call("action", ["name": "run", "text": "echo hi"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(reply["executed"] as? Bool, false)
        XCTAssertEqual(reply["shellForeground"] as? Bool, false)
        XCTAssertTrue(panel.isShown)
        XCTAssertEqual(session.sentPayloads.count, 1)
        XCTAssertEqual(String(decoding: session.sentPayloads[0], as: UTF8.self), "echo hi")
    }

    func testRunRefusesMultiLineAndEmptyWithoutShowingPanel() {
        let multi = call("action", ["name": "run", "text": "echo one\necho two"])
        XCTAssertEqual(multi["ok"] as? Bool, false)
        XCTAssertFalse(panel.isShown)
        XCTAssertTrue(session.sentPayloads.isEmpty)

        let empty = call("action", ["name": "run", "text": "   "])
        XCTAssertEqual(empty["ok"] as? Bool, false)
        XCTAssertFalse(panel.isShown)
    }

    func testNewSessionRestartsAndShowsPanel() {
        let reply = call("action", ["name": "new-session"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(reply["running"] as? Bool, true)
        XCTAssertEqual(session.restartCount, 1)
        XCTAssertTrue(panel.isShown)
    }

    func testOpenInUsesCurrentDirectoryAndOpener() {
        session.currentDirectory = "/tmp/termhud-open-test"
        let reply = call("action", ["name": "open-in", "app": "Terminal"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(reply["directory"] as? String, "/tmp/termhud-open-test")
        XCTAssertEqual(reply["app"] as? String, "Terminal")
        XCTAssertEqual(opener.opened.count, 1)
        XCTAssertEqual(opener.opened[0].path, "/tmp/termhud-open-test")
    }

    func testSettingsSetValidatesAndApplies() {
        XCTAssertEqual(call("settings", ["action": "set", "fontSize": "15", "opacity": "0.8", "dropEdge": "bottom", "keepSessionOnHide": "0"])["ok"] as? Bool, true)
        XCTAssertEqual(host.model.settings.fontSize, 15)
        XCTAssertEqual(host.model.settings.opacity, 0.8)
        XCTAssertEqual(host.model.settings.dropEdge, .bottom)
        XCTAssertEqual(host.model.settings.keepSessionOnHide, false)
        XCTAssertEqual(session.appliedSettings.last, host.model.settings)

        // All-or-nothing rejection on invalid setting.
        XCTAssertEqual(call("settings", ["action": "set", "fontSize": "12", "opacity": "9.0"])["ok"] as? Bool, false)
        XCTAssertEqual(host.model.settings.fontSize, 15)
    }

    func testUnknownPanel() {
        XCTAssertEqual(call("panel", ["id": "nope", "action": "show"])["ok"] as? Bool, false)
    }

    func testCommandRunnerExecutesToggleAndRunCommands() {
        let runner = HUDCommandRunner(router: host.router)
        var toggleReply: [String: Any] = [:]
        runner.run("toggle", origin: .hotkey) { toggleReply = $0 }
        XCTAssertEqual(toggleReply["ok"] as? Bool, true)
        XCTAssertEqual(toggleReply["visible"] as? Bool, true)
        XCTAssertTrue(panel.lastShowTookFocus, "hotkey toggle sends reason=summon and takes focus")

        var hideReply: [String: Any] = [:]
        runner.run("toggle", origin: .hotkey) { hideReply = $0 }
        XCTAssertEqual(hideReply["ok"] as? Bool, true)
        XCTAssertEqual(hideReply["visible"] as? Bool, false)

        var runReply: [String: Any] = [:]
        runner.run("run", origin: .palette, input: "pwd") { runReply = $0 }
        XCTAssertEqual(runReply["ok"] as? Bool, true)
        XCTAssertEqual(runReply["executed"] as? Bool, true)
    }
}
