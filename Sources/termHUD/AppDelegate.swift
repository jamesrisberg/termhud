import AppKit
import HUDKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var panel: PanelController!
    private var control: ControlHost!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu bar app has no main menu, so without this ⌘C/⌘V/⌘X/⌘A/⌘Z do nothing in the terminal.
        HUDEditMenu.install(appName: "termHUD")

        let args = CommandLine.arguments
        let snapshotIndex = args.firstIndex(of: "--snapshot").flatMap { args.indices.contains($0 + 1) ? $0 : nil }
        let isSnapshot = snapshotIndex != nil

        // A `--snapshot` run only draws: no control socket (a running app owns that name, and
        // starting the socket announces the app to MacHUD), no hotkey, no menu bar item, no
        // real user shell, and nothing that reads a secret or user dotfiles.
        model = AppModel(settingsURL: isSnapshot ? nil : AppEnvironment.settingsURL)
        panel = PanelController(model: model)
        control = ControlHost(model: model, panel: panel)

        if !isSnapshot {
            control.start()
            setupStatusItem()
            // Menu bar consolidation: MacHUD shows this menu inside its own (`menu`, `menu-invoke`)
            // and the icon hides while it does. The `menuBar.consumed` opt-out is kept in
            // <home>/menubar.json, so it follows TERMHUD_HOME.
            control.router.menuProvider = { [weak self] in self?.statusItem.menu }
            HUDStatusItemPolicy.attach(statusItem, appID: control.manifest.id, store: .home(AppEnvironment.baseDirectory))
            // Shortcuts are the manifest's `commands`. MacHUD registers them while it runs; on
            // its own the app registers their defaults and runs them through its router.
            HUDCommandHotKeys.attach(HUDCommandRunner(router: control.router), enabled: AppEnvironment.hotKeysEnabled)
        } else if let i = snapshotIndex {
            let url = URL(fileURLWithPath: args[i + 1])
            let modeIndex = args.firstIndex(of: "--snapshot-mode").flatMap { args.indices.contains($0 + 1) ? $0 + 1 : nil }
            let secureMode = modeIndex.map { args[$0] == "secure" } ?? false
            panel.session.loadSnapshotDemo(secureInput: secureMode)
            panel.show(HUDPanelTransition(reason: .hover))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                do {
                    try self?.panel.writeSnapshot(to: url)
                    print(url.path)
                } catch {
                    FileHandle.standardError.write(Data("termHUD: snapshot failed: \(error)\n".utf8))
                }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        panel?.shutdown()
        control?.stop()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = HUDStatusIcon.image(fallbackSymbol: "terminal", accessibilityDescription: "termHUD")
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "Show/Hide termHUD", action: #selector(togglePanel), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        let newSessionItem = NSMenuItem(title: "New Terminal Session", action: #selector(startNewSession), keyEquivalent: "")
        newSessionItem.target = self
        menu.addItem(newSessionItem)

        let openInItem = NSMenuItem(title: "Open Directory in Terminal", action: #selector(openInTerminal), keyEquivalent: "")
        openInItem.target = self
        menu.addItem(openInItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit termHUD", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func togglePanel() { panel.toggle(HUDPanelTransition(reason: .summon)) }
    @objc private func startNewSession() {
        panel.newSession()
        if !panel.isShown { panel.show(HUDPanelTransition(reason: .summon)) }
    }
    @objc private func openInTerminal() {
        control.openCurrentDirectory(preferredApp: nil) { _ in }
    }
}
