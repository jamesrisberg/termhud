import Foundation

/// Detects pressing Escape twice quickly to hide the terminal panel without breaking single
/// Escape in shells, `vim`, or IME candidate dismissal.
public struct DoubleEscapeDetector: Sendable {
    /// Maximum interval between two bare Escape presses that triggers a hide.
    public let window: TimeInterval
    private var lastEscapeAt: TimeInterval?

    public init(window: TimeInterval = 0.35) {
        self.window = window
    }

    /// Records a bare Escape key press at `timestamp`.
    /// Returns `true` when this is the second Escape within `window` (and resets state).
    /// When `isComposing` is true (IME marked text active), never triggers and resets state so
    /// the Escape cancels IME composition normally.
    public mutating func recordEscape(at timestamp: TimeInterval, isComposing: Bool) -> Bool {
        if isComposing {
            lastEscapeAt = nil
            return false
        }
        if let previous = lastEscapeAt, timestamp >= previous, (timestamp - previous) <= window {
            lastEscapeAt = nil
            return true
        }
        lastEscapeAt = timestamp
        return false
    }

    /// Resets any pending single-Escape timestamp (call on any other key press, hide, or resign).
    public mutating func reset() {
        lastEscapeAt = nil
    }
}
