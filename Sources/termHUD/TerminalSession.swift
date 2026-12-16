import AppKit
import Carbon
import Darwin
import Foundation
import SwiftTerm
import termHUDKit

/// Production Carbon driver for macOS Secure Keyboard Entry.
final class CarbonSecureEventInputDriver: SecureEventInputDriver {
    func enableSecureInput() -> Bool {
        EnableSecureEventInput() == noErr
    }

    func disableSecureInput() -> Bool {
        DisableSecureEventInput() == noErr
    }
}

/// Opens a working directory in the owner's terminal application (`action open-in`).
/// Injected so unit tests never launch external applications.
@MainActor
protocol TerminalAppOpening: AnyObject {
    func openDirectory(_ path: String, preferredApp: String?) throws -> String
}

enum TerminalOpenError: Error, CustomStringConvertible {
    case directoryNotFound(String)
    case appNotFound(String)

    var description: String {
        switch self {
        case .directoryNotFound(let path): return "directory does not exist: \(path)"
        case .appNotFound(let name): return "terminal app not found: \(name)"
        }
    }
}

@MainActor
final class WorkspaceTerminalOpener: TerminalAppOpening {
    static let preferredBundleIDs = [
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "dev.warp.Warp-Stable",
        "com.apple.Terminal",
    ]

    func openDirectory(_ path: String, preferredApp: String?) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            throw TerminalOpenError.directoryNotFound(path)
        }
        let appURL = try resolveTerminalApp(preferredApp: preferredApp)
        let dirURL = URL(fileURLWithPath: path, isDirectory: true)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([dirURL], withApplicationAt: appURL, configuration: config) { _, _ in }
        return appURL.deletingPathExtension().lastPathComponent
    }

    private func resolveTerminalApp(preferredApp: String?) throws -> URL {
        let workspace = NSWorkspace.shared
        if let requested = preferredApp?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
            if let byBundle = workspace.urlForApplication(withBundleIdentifier: requested) {
                return byBundle
            }
            let candidates = [
                "/Applications/\(requested).app",
                "/System/Applications/Utilities/\(requested).app",
                "/System/Applications/\(requested).app",
                requested,
            ]
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
            throw TerminalOpenError.appNotFound(requested)
        }
        for bundleID in Self.preferredBundleIDs {
            if let url = workspace.urlForApplication(withBundleIdentifier: bundleID) {
                return url
            }
        }
        throw TerminalOpenError.appNotFound("Terminal")
    }
}

/// Abstracts the terminal session backend so tests can verify `run`, `new-session`, `open-in`,
/// `keepSessionOnHide`, and focus behavior without spawning a real login shell.
@MainActor
protocol TerminalSessionControlling: AnyObject {
    var terminalNSView: NSView { get }
    var isRunning: Bool { get }
    var isComposingIME: Bool { get }
    var currentDirectory: String { get }
    var onStateChange: (() -> Void)? { get set }
    var onInstallTerminalView: ((NSView) -> Void)? { get set }

    func ensureStarted()
    func restartSession()
    func terminateSession()
    func apply(settings: AppSettings)
    func isShellForeground() -> Bool
    func sendBytes(_ bytes: [UInt8])
    func handleKeyActivity()
    func restartIfExited() -> Bool
    func updateSecureInput(panelIsKey: Bool)
    func releaseSecureInput()
    func loadSnapshotDemo(secureInput: Bool)
}

/// Curated 16-color dark ANSI palette tuned for readability over translucent HUD glass.
enum TerminalPalette {
    static let foreground = NSColor(calibratedRed: 0.91, green: 0.93, blue: 0.96, alpha: 1.0)
    static let backgroundBase = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
    static let caret = NSColor(calibratedRed: 0.45, green: 0.82, blue: 1.0, alpha: 0.92)
    static let selection = NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.72, alpha: 0.45)

    static let ansi16: [SwiftTerm.Color] = [
        // Normal 0-7
        SwiftTerm.Color(red8: 0x28, green8: 0x2C, blue8: 0x34), // black
        SwiftTerm.Color(red8: 0xE0, green8: 0x6C, blue8: 0x75), // red
        SwiftTerm.Color(red8: 0x98, green8: 0xC3, blue8: 0x79), // green
        SwiftTerm.Color(red8: 0xE5, green8: 0xC0, blue8: 0x7B), // yellow
        SwiftTerm.Color(red8: 0x61, green8: 0xAF, blue8: 0xEF), // blue
        SwiftTerm.Color(red8: 0xC6, green8: 0x78, blue8: 0xDD), // magenta
        SwiftTerm.Color(red8: 0x56, green8: 0xB6, blue8: 0xC2), // cyan
        SwiftTerm.Color(red8: 0xDC, green8: 0xDF, blue8: 0xE4), // white
        // Bright 8-15
        SwiftTerm.Color(red8: 0x5C, green8: 0x63, blue8: 0x70), // bright black
        SwiftTerm.Color(red8: 0xF2, green8: 0x8B, blue8: 0x94), // bright red
        SwiftTerm.Color(red8: 0xB5, green8: 0xE0, blue8: 0x94), // bright green
        SwiftTerm.Color(red8: 0xF5, green8: 0xD6, blue8: 0x99), // bright yellow
        SwiftTerm.Color(red8: 0x82, green8: 0xC4, blue8: 0xFF), // bright blue
        SwiftTerm.Color(red8: 0xD9, green8: 0x9B, blue8: 0xEC), // bright magenta
        SwiftTerm.Color(red8: 0x74, green8: 0xD0, blue8: 0xDC), // bright cyan
        SwiftTerm.Color(red8: 0xFF, green8: 0xFF, blue8: 0xFF), // bright white
    ]

    static func font(for settings: AppSettings) -> NSFont {
        let size = CGFloat(settings.fontSize)
        if !settings.fontName.isEmpty, let custom = NSFont(name: settings.fontName, size: size) {
            return custom
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

/// Coalesces high-frequency PTY output callbacks onto a single pending main-queue refresh.
final class OutputRefreshCoalescer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = false

    /// Returns true if the caller should schedule a main-queue drain, false if one is already queued.
    func markPending() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if pending { return false }
        pending = true
        return true
    }

    /// Marks the queued drain as running so subsequent output can schedule another pass.
    func consume() {
        lock.lock()
        pending = false
        lock.unlock()
    }
}

/// Manages the live SwiftTerm `LocalProcessTerminalView`, persistent login shell pty,
/// working-directory inspection, and `SecureInputGuard`.
@MainActor
final class LiveTerminalSession: NSObject, TerminalSessionControlling, LocalProcessTerminalViewDelegate {
    private let model: AppModel
    private let secureGuard: SecureInputGuard
    private let outputRefresh = OutputRefreshCoalescer()
    private var terminalView: LocalProcessTerminalView
    private var pollTimer: Timer?
    private(set) var isPanelKey = false
    private var isSnapshotMode = false

    var onStateChange: (() -> Void)?
    var onInstallTerminalView: ((NSView) -> Void)?

    var terminalNSView: NSView { terminalView }
    var isRunning: Bool { terminalView.process.running }
    var isComposingIME: Bool { terminalView.hasMarkedText() }

    var currentDirectory: String {
        refreshDirectoryFromKernel()
        return model.currentDirectory
    }

    init(model: AppModel, secureDriver: SecureEventInputDriver = CarbonSecureEventInputDriver()) {
        self.model = model
        self.secureGuard = SecureInputGuard(driver: secureDriver)
        self.terminalView = Self.makeTerminalView(settings: model.settings)
        super.init()
        wireTerminalView(terminalView)
    }

    deinit {
        pollTimer?.invalidate()
        secureGuard.release()
    }

    private static func makeTerminalView(settings: AppSettings) -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: CGRect(x: 0, y: 0, width: 660, height: 340))
        view.translatesAutoresizingMaskIntoConstraints = false
        view.optionAsMetaKey = false
        view.translucentCellBackgrounds = true
        view.nativeForegroundColor = TerminalPalette.foreground
        view.nativeBackgroundColor = TerminalPalette.backgroundBase.withAlphaComponent(CGFloat(settings.opacity))
        view.caretColor = TerminalPalette.caret
        view.selectedTextBackgroundColor = TerminalPalette.selection
        view.installColors(TerminalPalette.ansi16)
        view.font = TerminalPalette.font(for: settings)
        return view
    }

    private func wireTerminalView(_ view: LocalProcessTerminalView) {
        view.processDelegate = self
        let coalescer = outputRefresh
        view.setProcessOutputHandler { [weak self] in
            guard coalescer.markPending() else { return }
            DispatchQueue.main.async { [weak self] in
                coalescer.consume()
                self?.refreshPTYState()
            }
        }
    }

    func handleKeyActivity() {
        refreshPTYState()
    }

    func restartIfExited() -> Bool {
        guard !isSnapshotMode, !terminalView.process.running, !terminalView.process.windingDown else { return false }
        restartSession()
        return true
    }

    func ensureStarted() {
        guard !isSnapshotMode else { return }
        if terminalView.process.running { return }
        if terminalView.process.windingDown {
            replaceTerminalViewAndStart()
            return
        }
        startShell(in: terminalView)
    }

    func restartSession() {
        guard !isSnapshotMode else { return }
        let wasKey = isPanelKey
        clearActiveSecureInput()
        replaceTerminalViewAndStart()
        updateSecureInput(panelIsKey: wasKey)
    }

    func terminateSession() {
        releaseSecureInput()
        stopPolling()
        if terminalView.process.running {
            terminalView.terminate()
        }
        model.isSessionRunning = false
        model.lastExitCode = nil
        onStateChange?()
    }

    func apply(settings: AppSettings) {
        terminalView.font = TerminalPalette.font(for: settings)
        terminalView.nativeBackgroundColor = TerminalPalette.backgroundBase.withAlphaComponent(CGFloat(settings.opacity))
        terminalView.backgroundOpacity = CGFloat(settings.opacity)
    }

    func isShellForeground() -> Bool {
        guard terminalView.process.running else { return false }
        let shellPID = terminalView.process.shellPid
        guard shellPID > 0, let state = inspectPTY() else { return false }
        return state.isSafeForRunExecution(shellPID: shellPID)
    }

    func sendBytes(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        terminalView.send(data: bytes[...])
    }

    func updateSecureInput(panelIsKey: Bool) {
        self.isPanelKey = panelIsKey
        if panelIsKey {
            startPolling()
        } else {
            stopPolling()
        }
        refreshPTYState()
    }

    func releaseSecureInput() {
        isPanelKey = false
        stopPolling()
        clearActiveSecureInput()
    }

    /// Releases any held Secure Keyboard Entry without forgetting whether the panel is still key
    /// (used when a shell exits or restarts while the panel stays focused).
    private func clearActiveSecureInput() {
        secureGuard.release()
        if model.secureInputActive {
            model.secureInputActive = false
        }
    }

    /// Populates deterministic ANSI sample output for `--snapshot` without spawning a real
    /// shell or reading user dotfiles / tokens.
    func loadSnapshotDemo(secureInput: Bool = false) {
        isSnapshotMode = true
        model.currentDirectory = "/Users/me/projects/demo"
        model.terminalTitle = "zsh — ~/projects/demo"
        model.isSessionRunning = true
        model.secureInputActive = secureInput
        let lines: [String]
        if secureInput {
            lines = [
                "\u{1B}[1;36m~/projects/demo\u{1B}[0m \u{1B}[32mmain\u{1B}[0m \u{1B}[90m❯\u{1B}[0m sudo -v",
                "Password:",
            ]
        } else {
            lines = [
                "\u{1B}[1;36m~/projects/demo\u{1B}[0m \u{1B}[32mmain\u{1B}[0m \u{1B}[90m❯\u{1B}[0m git status -sb",
                "\u{1B}[32m## main...origin/main\u{1B}[0m",
                " \u{1B}[33mM\u{1B}[0m Sources/termHUD/PanelController.swift",
                " \u{1B}[32mA\u{1B}[0m Tests/termHUDKitTests/SafetyGuardTests.swift",
                "",
                "\u{1B}[1;36m~/projects/demo\u{1B}[0m \u{1B}[32mmain\u{1B}[0m \u{1B}[90m❯\u{1B}[0m swift test --filter termHUDKitTests",
                "\u{1B}[32mTest Suite 'termHUDKitTests' passed.\u{1B}[0m",
                "\u{1B}[90mExecuted 18 tests, with 0 failures in 0.062 seconds\u{1B}[0m",
                "",
                "\u{1B}[1;36m~/projects/demo\u{1B}[0m \u{1B}[32mmain\u{1B}[0m \u{1B}[90m❯\u{1B}[0m ",
            ]
        }
        terminalView.feed(text: lines.joined(separator: "\r\n"))
    }

    // MARK: - Private helpers

    private func replaceTerminalViewAndStart() {
        let old = terminalView
        old.processDelegate = nil
        old.setProcessOutputHandler(nil)
        if old.process.running {
            old.terminate()
        }
        let fresh = Self.makeTerminalView(settings: model.settings)
        terminalView = fresh
        wireTerminalView(fresh)
        onInstallTerminalView?(fresh)
        startShell(in: fresh)
    }

    private func startShell(in view: LocalProcessTerminalView) {
        let executable = ShellConfig.resolveShell(configured: model.settings.shell)
        let execName = ShellConfig.loginExecName(for: executable)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let environment = ShellConfig.buildEnvironment(shell: executable, appVersion: version)
        let home = NSHomeDirectory()

        model.currentDirectory = home
        model.terminalTitle = ""
        model.lastExitCode = nil
        model.notice = nil

        // Prevent the forked login shell from inheriting open control/subscribe socket FDs.
        PTYInspector.markOpenDescriptorsCloseOnExec()
        view.startProcess(
            executable: executable,
            args: [],
            environment: environment,
            execName: execName,
            currentDirectory: home
        )
        model.isSessionRunning = view.process.running
        onStateChange?()
    }

    private func inspectPTY() -> PTYState? {
        guard case .success(let fd?) = terminalView.process.duplicatePrimaryDescriptor() else { return nil }
        defer { close(fd) }
        return PTYInspector.inspect(ptyFD: fd)
    }

    private func refreshPTYState() {
        guard !isSnapshotMode else { return }
        let needsSecure = isPanelKey && terminalView.process.running && (inspectPTY()?.needsSecureInput ?? false)
        let active = secureGuard.update(panelIsKey: isPanelKey, ptyNeedsSecureInput: needsSecure)
        if model.secureInputActive != active {
            model.secureInputActive = active
        }
        refreshDirectoryFromKernel()
    }

    private func refreshDirectoryFromKernel() {
        guard !isSnapshotMode, terminalView.process.running else { return }
        let shellPID = terminalView.process.shellPid
        guard shellPID > 0 else { return }
        if let dir = PTYInspector.currentWorkingDirectory(pid: shellPID), dir != model.currentDirectory {
            model.currentDirectory = dir
        }
    }

    private func startPolling() {
        guard pollTimer == nil, !isSnapshotMode else { return }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPTYState() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard source === terminalView else { return }
        model.terminalTitle = title
        onStateChange?()
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard source === terminalView else { return }
        if let parsed = ShellConfig.parseOSC7Directory(directory) {
            model.currentDirectory = parsed
            onStateChange?()
        }
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard source === terminalView else { return }
        clearActiveSecureInput()
        model.isSessionRunning = false
        model.lastExitCode = exitCode
        let statusNote = exitCode.map { "exit \($0)" } ?? "terminated"
        terminalView.feed(text: "\r\n\u{1B}[90m[Session ended (\(statusNote)) — press Return for a new shell]\u{1B}[0m\r\n")
        onStateChange?()
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        guard source === terminalView else { return }
        clearActiveSecureInput()
        model.isSessionRunning = false
        model.notice = "Shell failed to start: \(error)"
        onStateChange?()
    }

    func simulateProcessTerminatedForTesting(exitCode: Int32?) {
        processTerminated(source: terminalView, exitCode: exitCode)
    }
}
