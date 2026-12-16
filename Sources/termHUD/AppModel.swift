import Foundation
import termHUDKit

/// Observable state shared between the terminal session, the panel header, and `ControlHost`.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var settings: AppSettings
    /// Current working directory reported by the kernel (`proc_pidinfo`) or OSC 7.
    @Published var currentDirectory: String
    /// Window title reported by the terminal (OSC 0/2).
    @Published var terminalTitle: String = ""
    /// Whether a shell process is currently running.
    @Published var isSessionRunning = false
    /// Exit status of the most recent terminated shell (nil while running or before first start).
    @Published var lastExitCode: Int32?
    /// True while macOS Secure Keyboard Entry is actively held for a password prompt.
    @Published var secureInputActive = false
    /// Last non-fatal notice shown briefly in the header (e.g. launch failure).
    @Published var notice: String?

    let settingsURL: URL?
    /// Called whenever settings change so the terminal view updates font, opacity, etc.
    var onSettingsChange: ((AppSettings) -> Void)?

    /// `settingsURL` nil keeps everything in memory (tests and snapshots).
    init(settingsURL: URL?, initialDirectory: String = NSHomeDirectory()) {
        self.settingsURL = settingsURL
        self.settings = settingsURL.map(AppSettings.load(from:)) ?? AppSettings()
        self.currentDirectory = initialDirectory
    }

    var displayDirectory: String {
        ShellConfig.abbreviatingHome(currentDirectory)
    }

    /// One-line status reported in `state` / `subscribe` events.
    var statusText: String {
        if !isSessionRunning, let code = lastExitCode {
            return "Exited (\(code)) — \(displayDirectory)"
        }
        if !terminalTitle.isEmpty {
            return terminalTitle
        }
        return displayDirectory
    }

    func updateSettings(_ values: [String: String]) throws {
        let next = try settings.applying(values)
        if let settingsURL { try next.save(to: settingsURL) }
        settings = next
        onSettingsChange?(next)
    }
}
