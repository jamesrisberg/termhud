import Darwin
import Foundation
import XCTest
import termHUDKit

private final class FakeSecureInputDriver: SecureEventInputDriver {
    var enableCount = 0
    var disableCount = 0
    var active = false

    func enableSecureInput() -> Bool {
        enableCount += 1
        active = true
        return true
    }

    func disableSecureInput() -> Bool {
        disableCount += 1
        active = false
        return true
    }
}

final class SafetyGuardTests: XCTestCase {
    func testPTYStateDetectsPasswordPromptOnlyWhenCanonicalAndEchoOff() {
        let normalPrompt = PTYState.from(lflag: tcflag_t(ICANON | ECHO), foregroundPGID: 100)
        XCTAssertFalse(normalPrompt.needsSecureInput)

        let passwordPrompt = PTYState.from(lflag: tcflag_t(ICANON), foregroundPGID: 200)
        XCTAssertTrue(passwordPrompt.needsSecureInput)

        let rawModeApp = PTYState.from(lflag: 0, foregroundPGID: 300)
        XCTAssertFalse(rawModeApp.needsSecureInput)

        let myPID = getpid()
        let myPGID = getpgid(myPID)
        let shellPrompt = PTYState.from(lflag: tcflag_t(ICANON | ECHO), foregroundPGID: myPGID)
        XCTAssertTrue(shellPrompt.isSafeForRunExecution(shellPID: myPID))

        // Shell-builtin `read -s`: shell is foreground, but echo is off (password prompt).
        let shellReadSecret = PTYState.from(lflag: tcflag_t(ICANON), foregroundPGID: myPGID)
        XCTAssertTrue(shellReadSecret.isShellForeground(shellPID: myPID))
        XCTAssertTrue(shellReadSecret.needsSecureInput)
        XCTAssertFalse(shellReadSecret.isSafeForRunExecution(shellPID: myPID))
    }

    func testPTYInspectorReadsRealOpenPTYTermiosAndCurrentProcessCWD() throws {
        var primary: Int32 = -1
        var secondary: Int32 = -1
        XCTAssertEqual(openpty(&primary, &secondary, nil, nil, nil), 0)
        defer {
            if primary >= 0 { close(primary) }
            if secondary >= 0 { close(secondary) }
        }

        var tio = termios()
        XCTAssertEqual(tcgetattr(secondary, &tio), 0)
        tio.c_lflag |= tcflag_t(ICANON | ECHO)
        XCTAssertEqual(tcsetattr(secondary, TCSANOW, &tio), 0)
        let normal = try XCTUnwrap(PTYInspector.inspect(ptyFD: primary))
        XCTAssertTrue(normal.isCanonical)
        XCTAssertTrue(normal.isEchoEnabled)
        XCTAssertFalse(normal.needsSecureInput)

        tio.c_lflag &= ~tcflag_t(ECHO)
        XCTAssertEqual(tcsetattr(secondary, TCSANOW, &tio), 0)
        let hidden = try XCTUnwrap(PTYInspector.inspect(ptyFD: primary))
        XCTAssertTrue(hidden.isCanonical)
        XCTAssertFalse(hidden.isEchoEnabled)
        XCTAssertTrue(hidden.needsSecureInput)

        let cwd = PTYInspector.currentWorkingDirectory(pid: getpid())
        XCTAssertNotNil(cwd)
        XCTAssertTrue(cwd?.hasPrefix("/") == true)
    }

    func testMarkOpenDescriptorsCloseOnExecSetsFlagOnOpenPipe() {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(pipe(&fds), 0)
        defer {
            if fds[0] >= 0 { close(fds[0]) }
            if fds[1] >= 0 { close(fds[1]) }
        }
        XCTAssertEqual(fcntl(fds[0], F_GETFD) & FD_CLOEXEC, 0)
        _ = PTYInspector.markOpenDescriptorsCloseOnExec()
        XCTAssertNotEqual(fcntl(fds[0], F_GETFD) & FD_CLOEXEC, 0)
        XCTAssertNotEqual(fcntl(fds[1], F_GETFD) & FD_CLOEXEC, 0)
    }

    func testSecureInputGuardBalancesEnableAndDisableStrictly() {
        let driver = FakeSecureInputDriver()
        do {
            let guardObj = SecureInputGuard(driver: driver)
            XCTAssertFalse(guardObj.update(panelIsKey: false, ptyNeedsSecureInput: true))
            XCTAssertEqual(driver.enableCount, 0)

            XCTAssertFalse(guardObj.update(panelIsKey: true, ptyNeedsSecureInput: false))
            XCTAssertEqual(driver.enableCount, 0)

            // Both key and password prompt: enables once.
            XCTAssertTrue(guardObj.update(panelIsKey: true, ptyNeedsSecureInput: true))
            XCTAssertTrue(guardObj.update(panelIsKey: true, ptyNeedsSecureInput: true))
            XCTAssertEqual(driver.enableCount, 1)
            XCTAssertEqual(driver.disableCount, 0)

            // Losing key releases immediately.
            XCTAssertFalse(guardObj.update(panelIsKey: false, ptyNeedsSecureInput: true))
            XCTAssertEqual(driver.disableCount, 1)

            // Re-acquiring enables again; deinit must balance it.
            XCTAssertTrue(guardObj.update(panelIsKey: true, ptyNeedsSecureInput: true))
            XCTAssertEqual(driver.enableCount, 2)
        }
        XCTAssertEqual(driver.disableCount, 2)
        XCTAssertFalse(driver.active)
    }

    func testDoubleEscapeDetectorRequiresTwoQuickEscapesAndRespectsIME() {
        var detector = DoubleEscapeDetector(window: 0.35)

        // Single Escape never hides.
        XCTAssertFalse(detector.recordEscape(at: 10.0, isComposing: false))
        // Second Escape within window hides.
        XCTAssertTrue(detector.recordEscape(at: 10.25, isComposing: false))
        // Third Escape starts a fresh cycle (does not immediately re-trigger).
        XCTAssertFalse(detector.recordEscape(at: 10.30, isComposing: false))

        // Slow second Escape does not hide.
        XCTAssertFalse(detector.recordEscape(at: 11.00, isComposing: false))
        // Other key resets pending Escape.
        detector.reset()
        XCTAssertFalse(detector.recordEscape(at: 11.10, isComposing: false))

        // IME composing suppresses double Escape and clears prior press.
        XCTAssertFalse(detector.recordEscape(at: 11.20, isComposing: true))
        XCTAssertFalse(detector.recordEscape(at: 11.30, isComposing: false))
    }
}
