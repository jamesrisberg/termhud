import Darwin
import Foundation

/// Pure shell launch configuration, environment construction, and directory formatting helpers.
public enum ShellConfig {
    public static let fallbackShell = "/bin/zsh"

    /// Resolves the shell executable to launch: configured setting if executable, then `SHELL`
    /// from environment, then the user's passwd database shell, then `/bin/zsh`.
    public static func resolveShell(
        configured: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        passwdShell: String? = currentPasswdShell(),
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String {
        let candidates: [String?] = [
            configured.trimmingCharacters(in: .whitespacesAndNewlines),
            environment["SHELL"],
            passwdShell,
            fallbackShell,
        ]
        for case let candidate? in candidates {
            guard !candidate.isEmpty, candidate.hasPrefix("/"), isExecutable(candidate) else { continue }
            return candidate
        }
        return fallbackShell
    }

    /// Reads the current user's login shell from `getpwuid(getuid())`.
    public static func currentPasswdShell() -> String? {
        guard let pw = getpwuid(getuid()), let raw = pw.pointee.pw_shell else { return nil }
        let path = String(cString: raw)
        return path.isEmpty ? nil : path
    }

    /// Login-shell `argv[0]`: leading `-` plus the executable's basename (e.g. `"/bin/zsh"` -> `"-zsh"`).
    public static func loginExecName(for executable: String) -> String {
        let name = URL(fileURLWithPath: executable).lastPathComponent
        return "-" + (name.isEmpty ? "zsh" : name)
    }

    /// Clean environment for the login shell inside the pty. Preserves user identity and locale
    /// keys from the parent environment while setting xterm-256color / truecolor metadata and
    /// omitting termHUD's own test-isolation variables.
    public static func buildEnvironment(
        shell: String,
        appVersion: String? = nil,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        var env: [String: String] = [:]
        let preservedKeys = [
            "HOME", "USER", "LOGNAME", "TMPDIR", "SSH_AUTH_SOCK",
            "DISPLAY", "LANG", "LC_ALL", "LC_CTYPE",
        ]
        for key in preservedKeys {
            if let value = baseEnvironment[key], !value.isEmpty {
                env[key] = value
            }
        }
        if env["LANG"] == nil && env["LC_ALL"] == nil && env["LC_CTYPE"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "termHUD"
        if let appVersion, !appVersion.isEmpty {
            env["TERM_PROGRAM_VERSION"] = appVersion
        }
        env["SHELL"] = shell
        return env.keys.sorted().map { "\($0)=\(env[$0]!)" }
    }

    /// Parses an OSC 7 directory report (`file://hostname/path/to/dir` or raw `/path`) into a
    /// local filesystem path. Returns nil for empty or non-file values.
    public static func parseOSC7Directory(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/") { return trimmed }
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "file" else { return nil }
        let path = url.path(percentEncoded: false)
        return path.isEmpty ? nil : path
    }

    /// Shortens `path` by replacing the user's home prefix with `~` for status and header display.
    public static func abbreviatingHome(_ path: String, home: String = NSHomeDirectory()) -> String {
        let normalizedHome = home.hasSuffix("/") && home.count > 1 ? String(home.dropLast()) : home
        guard !normalizedHome.isEmpty else { return path }
        if path == normalizedHome { return "~" }
        if path.hasPrefix(normalizedHome + "/") {
            return "~" + path.dropFirst(normalizedHome.count)
        }
        return path
    }
}
