import Foundation

/// Validation and byte preparation for the `run` command (`action name=run text=...`).
///
/// Safety rules:
/// - Empty or whitespace-only commands are rejected.
/// - Multi-line text (CR, LF, NEL, line/paragraph separators) and NUL bytes are always refused,
///   so an unreviewed paste or injected newline can never execute multiple commands.
/// - When the login shell is the pty's foreground process group, clears any half-typed prompt
///   line (`⌃E ⌃U`, recoverable via `⌃Y`) and sends the command followed by Return (`\r`).
/// - When another program (e.g. `vim`, `ssh`, `sudo`, `less`) owns the foreground process group,
///   types the text **without** clearing the line and **without** pressing Return.
public enum RunCommand {
    public struct Prepared: Equatable, Sendable {
        /// Bytes to write into the pty.
        public let bytes: [UInt8]
        /// True when Return was appended (shell was the foreground process group).
        public let executed: Bool
        /// The validated single-line command text.
        public let text: String

        public init(bytes: [UInt8], executed: Bool, text: String) {
            self.bytes = bytes
            self.executed = executed
            self.text = text
        }
    }

    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case empty
        case multiLine
        case controlCharacter

        public var description: String {
            switch self {
            case .empty: return "run requires non-empty text"
            case .multiLine: return "multi-line commands are not allowed"
            case .controlCharacter: return "command text cannot contain NUL bytes"
            }
        }
    }

    /// Control-E (end of line) + Control-U (kill to start of line, saved in readline/zle kill ring).
    public static let clearPromptPrefix = "\u{05}\u{15}"

    /// Validates `rawText` and returns the exact bytes to feed to the pty.
    public static func prepare(_ rawText: String, shellIsForeground: Bool) -> Result<Prepared, ValidationError> {
        if rawText.unicodeScalars.contains("\0") {
            return .failure(.controlCharacter)
        }
        if containsLineBreak(rawText) {
            return .failure(.multiLine)
        }
        let trimmed = rawText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return .failure(.empty)
        }
        if shellIsForeground {
            let payload = clearPromptPrefix + rawText + "\r"
            return .success(Prepared(bytes: Array(payload.utf8), executed: true, text: rawText))
        } else {
            return .success(Prepared(bytes: Array(rawText.utf8), executed: false, text: rawText))
        }
    }

    /// True if `text` contains any Unicode line-break character (`\n`, `\r`, NEL, LS, PS).
    public static func containsLineBreak(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x000A, 0x000D, 0x0085, 0x2028, 0x2029: return true
            default: return false
            }
        }
    }
}
