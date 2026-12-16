import AppKit
import HUDKit
import termHUDKit

/// termHUD's side of the MacHUD contract: serves the control socket at
/// `~/Library/Application Support/MacHUD/sockets/termhud.sock` through HUDKit's router.
/// See docs/CONTRACT.md for the verbs.
@MainActor
final class ControlHost: HUDPanelHost {
    nonisolated static let panelID = "main"
    /// The actions `performAction` handles; every command's action is one of them (ManifestTests).
    static let actions = ["run", "new-session", "open-in", "show", "hide", "toggle"]

    /// Used when running outside a bundle (`swift run`, tests); mirrors Resources/machud.json.
    static let builtinManifest = HUDManifest(
        id: "xyz.machud.termhud",
        name: "termHUD",
        socket: "termhud",
        panels: [
            HUDManifest.Panel(
                id: panelID,
                title: "termHUD",
                symbol: "terminal",
                defaultSize: HUDSize(PanelController.size),
                verbs: ["show", "hide", "toggle", "frame", "run", "new-session", "open-in"],
                settingsSchema: "settings.json",
                kind: .hover,
                order: 90
            ),
        ],
        iconName: "terminal",
        commands: [
            HUDCommand(
                id: "toggle",
                title: "Show termHUD",
                panel: panelID,
                hotkey: HUDHotKey(key: "t", modifiers: ["control", "option"]),
                keywords: ["terminal", "shell", "console"]
            ),
            HUDCommand(
                id: "run",
                title: "Run in termHUD",
                help: "Type a command into the terminal session and show the panel.",
                action: "run",
                input: HUDCommand.Input(arg: "text", placeholder: "Command to run"),
                agents: false,
                keywords: ["command", "shell", "exec", "terminal"]
            ),
            HUDCommand(
                id: "new-session",
                title: "New terminal session",
                help: "End the running shell and start a fresh login shell.",
                action: "new-session",
                confirm: true,
                keywords: ["reset", "restart", "shell"]
            ),
            HUDCommand(
                id: "open-in",
                title: "Open working directory in Terminal",
                help: "Open the shell's current directory in your terminal app.",
                action: "open-in",
                keywords: ["terminal", "cwd", "directory", "folder"]
            ),
        ]
    )

    let manifest: HUDManifest
    let server: HUDSocketServer
    private(set) var router: HUDControlRouter!
    let model: AppModel
    let panel: PanelController
    let terminalOpener: TerminalAppOpening

    init(
        model: AppModel,
        panel: PanelController,
        terminalOpener: TerminalAppOpening? = nil,
        socketPath: String? = nil
    ) {
        self.model = model
        self.panel = panel
        self.terminalOpener = terminalOpener ?? WorkspaceTerminalOpener()
        manifest = HUDManifest.main ?? Self.builtinManifest
        server = HUDSocketServer(
            path: socketPath ?? HUDSocket.path(for: AppEnvironment.socketName(default: manifest.socket)),
            label: "termhud.socket"
        )
        router = HUDControlRouter(host: self, server: server, manifest: manifest)
        panel.onOpenInTerminal = { [weak self] in
            self?.openCurrentDirectory(preferredApp: nil) { _ in }
        }
    }

    func start() {
        router.install()
        if !server.start() { NSLog("termHUD: control socket failed to start at %@", server.path) }
        panel.onStateChange = { [weak self] in self?.router.publishState() }
    }

    func stop() { server.stop() }

    // MARK: - HUDPanelHost

    var panelDescriptors: [HUDManifest.Panel] { manifest.panels }

    var panelStates: [HUDPanelState] {
        [HUDPanelState(id: Self.panelID, visible: panel.isShown, status: model.statusText)]
    }

    private func check(_ id: String) throws {
        guard id == Self.panelID else { throw HUDControlError.noSuchPanel(id) }
    }

    func showPanel(_ id: String) throws { try check(id); panel.show() }
    func hidePanel(_ id: String) throws { try check(id); panel.hide() }

    func showPanel(_ id: String, options: [String: String]) throws {
        try check(id)
        panel.show(HUDPanelTransition(options))
    }

    func hidePanel(_ id: String, options: [String: String]) throws {
        try check(id)
        panel.hide(HUDPanelTransition(options))
    }

    func setPanelFrame(_ id: String, frame: CGRect) throws {
        try check(id)
        guard frame.width >= 100, frame.height >= 60 else { throw HUDControlError.invalid("frame too small") }
        panel.setFrame(frame)
    }

    // MARK: Settings

    func settings() -> [String: Any] { model.settings.json }

    func updateSettings(_ values: [String: String]) throws {
        do {
            try model.updateSettings(values)
        } catch let error as AppSettings.SettingsError {
            throw HUDControlError.invalid(error.description)
        }
        router.publishState()
    }

    // MARK: Actions

    func performAction(_ name: String, args: [String: String], done: @escaping ([String: Any]) -> Void) {
        switch name {
        case "run":
            let rawText = args["text"] ?? ""
            // Validate single-line / non-empty before touching the panel or pty.
            if case .failure(let error) = RunCommand.prepare(rawText, shellIsForeground: true) {
                done(["ok": false, "error": error.description])
                return
            }
            panel.show(HUDPanelTransition(reason: .summon))
            let shellForeground = panel.session.isShellForeground()
            switch RunCommand.prepare(rawText, shellIsForeground: shellForeground) {
            case .success(let prepared):
                panel.session.sendBytes(prepared.bytes)
                done([
                    "ok": true,
                    "executed": prepared.executed,
                    "shellForeground": shellForeground,
                    "visible": panel.isShown,
                ])
            case .failure(let error):
                done(["ok": false, "error": error.description])
            }

        case "new-session":
            panel.newSession()
            if !panel.isShown {
                panel.show(HUDPanelTransition(reason: .summon))
            }
            router.publishState()
            done(["ok": true, "running": panel.session.isRunning, "visible": panel.isShown])

        case "open-in":
            openCurrentDirectory(preferredApp: args["app"], done: done)

        case "show", "hide", "toggle":
            switch name {
            case "show": panel.show()
            case "hide": panel.hide()
            default: panel.toggle()
            }
            done(["ok": true, "visible": panel.isShown])

        default:
            done(["ok": false, "error": "unknown action \(name) (\(Self.actions.joined(separator: ", ")))"])
        }
    }

    func openCurrentDirectory(preferredApp: String?, done: @escaping ([String: Any]) -> Void) {
        let dir = panel.session.currentDirectory
        do {
            let appName = try terminalOpener.openDirectory(dir, preferredApp: preferredApp)
            done(["ok": true, "directory": dir, "app": appName])
        } catch {
            done(["ok": false, "error": "\(error)"])
        }
    }

    func quit() {
        panel.shutdown()
        NSApp.terminate(nil)
    }
}
