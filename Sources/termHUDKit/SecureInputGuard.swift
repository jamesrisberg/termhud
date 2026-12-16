import Foundation

/// Abstraction over macOS Carbon's `EnableSecureEventInput` / `DisableSecureEventInput` so
/// unit tests can verify exact 1:1 pairing without touching the host Mac's secure input state.
public protocol SecureEventInputDriver: AnyObject {
    @discardableResult func enableSecureInput() -> Bool
    @discardableResult func disableSecureInput() -> Bool
}

/// Manages macOS Secure Keyboard Entry so it is active ONLY while:
/// 1. The terminal panel is the key window, AND
/// 2. The pty is in a password-prompt state (`ICANON && !ECHO`, e.g. `sudo`).
///
/// Guarantees strict 1:1 balancing of enable/disable calls and immediate release on hide,
/// resign key, process exit, or termination.
public final class SecureInputGuard {
    private let driver: SecureEventInputDriver
    public private(set) var isEnabled = false

    public init(driver: SecureEventInputDriver) {
        self.driver = driver
    }

    /// Updates secure input state based on current panel focus and pty echo state.
    @discardableResult
    public func update(panelIsKey: Bool, ptyNeedsSecureInput: Bool) -> Bool {
        let shouldEnable = panelIsKey && ptyNeedsSecureInput
        if shouldEnable && !isEnabled {
            if driver.enableSecureInput() {
                isEnabled = true
            }
        } else if !shouldEnable && isEnabled {
            _ = driver.disableSecureInput()
            isEnabled = false
        }
        return isEnabled
    }

    /// Unconditionally disables secure input if currently held.
    public func release() {
        _ = update(panelIsKey: false, ptyNeedsSecureInput: false)
    }

    deinit {
        release()
    }
}
