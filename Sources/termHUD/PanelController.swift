import AppKit
import HUDKit
import SwiftUI
import termHUDKit

extension DropEdge {
    var hudEdge: HUDEdge {
        switch self {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .left
        case .right: return .right
        }
    }
}

/// Owns the hover terminal panel: a keyable, resizable, non-activating `HUDPanelWindow`
/// hosting a `HUDGlassView`, a slim header bar, and the live SwiftTerm terminal view.
///
/// Focus invariants:
/// - `reason=hover` shows the panel WITHOUT taking keyboard focus.
/// - Every other show (hotkey, click, `reason=summon`, `action run`, menu toggle) makes the
///   panel key and focuses the terminal view.
/// - Hiding releases Secure Keyboard Entry immediately and returns keyboard focus to the
///   previous application when the panel held focus.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 680, height: 380)
    static let minSize = CGSize(width: 400, height: 220)
    static let glassStyle = HUDGlassView.Style(cornerRadius: 16, borderWidth: 0.5, borderAlpha: 0.22, gloss: false)
    private static let headerHeight: CGFloat = 30

    let model: AppModel
    let session: TerminalSessionControlling
    let window: HUDPanelWindow

    private let glass = HUDGlassView(style: PanelController.glassStyle)
    private let contentContainer = NSView()
    private let terminalContainer = NSView()
    private let divider = NSView()
    private var headerHost: NSHostingView<PanelHeaderView>!
    private var keyMonitor: Any?
    private var escapeDetector = DoubleEscapeDetector()

    /// MacHUD's placement clears the entire dock, including both arms at a corner.
    private(set) var assignedFrame: CGRect?
    /// Whether the panel is meant to be on screen (`isVisible` stays true during a fade-out).
    private(set) var isShown = false
    /// The app that was frontmost before termHUD took focus; restored on hide.
    private(set) var previousApp: NSRunningApplication?
    /// Tracks whether the latest show took focus (for unit tests and hide focus restoration).
    private(set) var lastShowTookFocus = false
    /// Injectable in tests so focus-return tests never depend on which app is frontmost.
    var frontmostAppProvider: () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
    /// Injectable in tests so key-state transitions can be exercised deterministically.
    var isWindowKeyProvider: (() -> Bool)?

    private var windowIsKey: Bool { isWindowKeyProvider?() ?? window.isKeyWindow }

    /// Called when visibility or session status changes (for `state` events).
    var onStateChange: (() -> Void)?
    /// Called when the user clicks "Open in Terminal" in the header.
    var onOpenInTerminal: (() -> Void)?

    init(model: AppModel, session: TerminalSessionControlling? = nil) {
        self.model = model
        self.session = session ?? LiveTerminalSession(model: model)
        self.window = HUDPanelWindow(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: HUDPanelWindow.recipeStyleMask.union(.resizable),
            backing: .buffered,
            defer: false
        )
        super.init()

        window.keyable = true
        window.applyHUDRecipe(behavior: .hover)
        window.panelID = ControlHost.panelID
        window.title = "termHUD"
        window.identifier = NSUserInterfaceItemIdentifier("xyz.machud.termhud.main")
        window.becomesKeyOnlyIfNeeded = false
        window.minSize = Self.minSize
        window.delegate = self

        setupViews()
        wireCallbacks()
        installKeyMonitor()
        positionAtDropEdge()
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handlePanelKeyDown(event) ? nil : event
        }
    }

    /// Handles double-Escape hide and Return-to-restart after shell exit while leaving single
    /// Escape, IME composition, and all normal terminal input untouched.
    func handlePanelKeyDown(_ event: NSEvent) -> Bool {
        guard isShown else { return false }
        session.handleKeyActivity()
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 36, modifiers.isEmpty, !session.isRunning, session.restartIfExited() {
            escapeDetector.reset()
            session.updateSecureInput(panelIsKey: isShown && windowIsKey)
            return true
        }
        if event.keyCode == 53, modifiers.isEmpty {
            guard !event.isARepeat else { return false }
            if escapeDetector.recordEscape(at: event.timestamp, isComposing: session.isComposingIME) {
                hide()
                return true
            }
            return false
        }
        escapeDetector.reset()
        return false
    }

    private func setupViews() {
        glass.frame = CGRect(origin: .zero, size: Self.size)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true

        headerHost = NSHostingView(rootView: PanelHeaderView(
            model: model,
            onOpenInTerminal: { [weak self] in self?.onOpenInTerminal?() },
            onNewSession: { [weak self] in self?.newSession() },
            onHide: { [weak self] in self?.hide() }
        ))
        headerHost.translatesAutoresizingMaskIntoConstraints = false

        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor

        terminalContainer.translatesAutoresizingMaskIntoConstraints = false
        terminalContainer.wantsLayer = true

        contentContainer.addSubview(headerHost)
        contentContainer.addSubview(divider)
        contentContainer.addSubview(terminalContainer)

        glass.addSubview(contentContainer)
        NSLayoutConstraint.activate([
            contentContainer.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: glass.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: glass.bottomAnchor),

            headerHost.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            headerHost.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            headerHost.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            headerHost.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            divider.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            divider.topAnchor.constraint(equalTo: headerHost.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            terminalContainer.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 8),
            terminalContainer.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -8),
            terminalContainer.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            terminalContainer.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -8),
        ])

        installTerminalView(session.terminalNSView)
        window.contentView = glass
    }

    private func installTerminalView(_ view: NSView) {
        terminalContainer.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        terminalContainer.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: terminalContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: terminalContainer.trailingAnchor),
            view.topAnchor.constraint(equalTo: terminalContainer.topAnchor),
            view.bottomAnchor.constraint(equalTo: terminalContainer.bottomAnchor),
        ])
        if isShown && window.isKeyWindow {
            window.makeFirstResponder(view)
        }
    }

    private func wireCallbacks() {
        model.onSettingsChange = { [weak self] settings in
            self?.session.apply(settings: settings)
        }
        session.onStateChange = { [weak self] in
            self?.onStateChange?()
        }
        session.onInstallTerminalView = { [weak self] view in
            self?.installTerminalView(view)
        }
    }

    /// Shows the panel, starting the persistent login shell lazily if needed.
    /// Takes keyboard focus on every show except `reason=hover`.
    func show(_ transition: HUDPanelTransition = HUDPanelTransition()) {
        session.ensureStarted()

        let shouldFocus = HUDPanelWindow.takesFocus(transition)
        lastShowTookFocus = shouldFocus
        if shouldFocus, !windowIsKey, previousApp == nil {
            capturePreviousApp()
        }

        isShown = true
        if let from = transition.from {
            let frame = assignedFrame ?? transition.panelFrame(size: window.frame.size) ?? window.frame
            HUDAnimation.slide(in: window, from: from, to: frame)
        } else if let assigned = assignedFrame {
            HUDAnimation.fadeIn(window, to: assigned)
        } else {
            let frame = defaultDropFrame()
            HUDAnimation.slide(in: window, from: model.settings.dropEdge.hudEdge, to: frame)
        }

        if shouldFocus {
            window.activateOnShow(transition)
            window.makeFirstResponder(session.terminalNSView)
            session.updateSecureInput(panelIsKey: windowIsKey)
        }
        onStateChange?()
    }

    /// Hides the panel, releasing Secure Keyboard Entry immediately and returning focus
    /// to the previous application if the panel was key.
    func hide(_ transition: HUDPanelTransition = HUDPanelTransition()) {
        guard isShown else { return }
        let hadFocus = windowIsKey || lastShowTookFocus
        isShown = false
        lastShowTookFocus = false
        escapeDetector.reset()
        session.releaseSecureInput()

        if hadFocus {
            returnFocusToPreviousApp()
        } else {
            previousApp = nil
        }

        if let to = transition.to {
            HUDAnimation.slideOut(window, toward: to)
        } else if assignedFrame == nil {
            HUDAnimation.slideOut(window, toward: model.settings.dropEdge.hudEdge)
        } else {
            HUDAnimation.fadeOut(window)
        }

        if !model.settings.keepSessionOnHide {
            session.terminateSession()
        }
        onStateChange?()
    }

    func toggle(_ transition: HUDPanelTransition = HUDPanelTransition()) {
        if isShown {
            hide(transition)
        } else {
            show(transition)
        }
    }

    func newSession() {
        session.restartSession()
        if isShown {
            window.makeFirstResponder(session.terminalNSView)
            session.updateSecureInput(panelIsKey: windowIsKey)
        }
    }

    func setFrame(_ frame: CGRect) {
        assignedFrame = frame
        window.setFrame(frame, display: true)
    }

    /// Releases secure input and terminates the running shell on app quit.
    func shutdown() {
        session.releaseSecureInput()
        session.terminateSession()
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        guard isShown else {
            session.releaseSecureInput()
            return
        }
        if previousApp == nil {
            capturePreviousApp()
        }
        window.makeFirstResponder(session.terminalNSView)
        session.updateSecureInput(panelIsKey: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        escapeDetector.reset()
        lastShowTookFocus = false
        previousApp = nil
        session.updateSecureInput(panelIsKey: false)
    }

    // MARK: - Focus & Layout helpers

    private func capturePreviousApp() {
        guard let front = frontmostAppProvider(),
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        previousApp = front
    }

    private func returnFocusToPreviousApp() {
        let target = previousApp
        previousApp = nil
        guard let target, !target.isTerminated,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        NSApp.yieldActivation(to: target)
        target.activate()
    }

    private func defaultDropFrame() -> CGRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            return window.frame
        }
        return DropEdgeLayout.frame(size: window.frame.size, edge: model.settings.dropEdge, in: visible)
    }

    private func positionAtDropEdge() {
        window.setFrame(defaultDropFrame(), display: false)
    }

    // MARK: - Snapshots

    /// `--snapshot <png>`: renders the panel's content over a dark stand-in for the glass (the
    /// real backdrop needs Screen Recording to capture), for docs and UI checks.
    func writeSnapshot(to url: URL) throws {
        contentContainer.layoutSubtreeIfNeeded()
        let view: NSView = contentContainer
        let size = view.bounds.size
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
              let context = NSGraphicsContext(bitmapImageRep: rep) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let rect = CGRect(origin: .zero, size: size)
        let radius = Self.glassStyle.cornerRadius
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let clip = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        clip.addClip()
        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.11, alpha: 1).setFill()
        rect.fill()
        NSGraphicsContext.restoreGraphicsState()

        view.cacheDisplay(in: view.bounds, to: rep)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.withAlphaComponent(Self.glassStyle.borderAlpha).setStroke()
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        border.lineWidth = 1
        border.stroke()
        NSGraphicsContext.restoreGraphicsState()

        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
    }
}
