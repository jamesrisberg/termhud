import Darwin
import Foundation

/// Snapshot of a pseudo-terminal's line discipline and foreground process group.
public struct PTYState: Equatable, Sendable {
    /// True when canonical (line-buffered) input mode is active (`ICANON`).
    public let isCanonical: Bool
    /// True when terminal echo is active (`ECHO`).
    public let isEchoEnabled: Bool
    /// Foreground process group ID reported by `tcgetpgrp`, or nil when unavailable.
    public let foregroundProcessGroup: pid_t?

    public init(isCanonical: Bool, isEchoEnabled: Bool, foregroundProcessGroup: pid_t?) {
        self.isCanonical = isCanonical
        self.isEchoEnabled = isEchoEnabled
        self.foregroundProcessGroup = foregroundProcessGroup
    }

    /// True when the pty is in a password-prompt state: canonical mode on and echo off
    /// (`ICANON && !ECHO`, used by `sudo`, `ssh`, `read -s`, `getpass`, `readpassphrase`).
    /// Raw/cbreak full-screen apps and readline shells (`bash`, `vim`, `less`, `top`) turn off
    /// both `ICANON` and `ECHO` and therefore do NOT trigger macOS Secure Keyboard Entry.
    public var needsSecureInput: Bool {
        isCanonical && !isEchoEnabled
    }

    /// True when the login shell itself (not a child command like `vim`, `ssh`, or `sudo`) is
    /// the foreground process group of the pty.
    public func isShellForeground(shellPID: pid_t) -> Bool {
        guard shellPID > 0, let fg = foregroundProcessGroup, fg > 0 else { return false }
        let shellPGID = getpgid(shellPID)
        if shellPGID > 0 {
            return fg == shellPGID || fg == shellPID
        }
        return fg == shellPID
    }

    /// True when `run` may safely execute a command with Return: the login shell itself owns
    /// the foreground process group AND is not currently at an echo-off password prompt (e.g.
    /// shell-builtin `read -s`).
    public func isSafeForRunExecution(shellPID: pid_t) -> Bool {
        isShellForeground(shellPID: shellPID) && !needsSecureInput
    }

    /// Builds a `PTYState` from raw POSIX `termios.c_lflag` bits and a foreground pgid.
    public static func from(lflag: tcflag_t, foregroundPGID: pid_t?) -> PTYState {
        let canonical = (lflag & tcflag_t(ICANON)) != 0
        let echo = (lflag & tcflag_t(ECHO)) != 0
        let fg = foregroundPGID.flatMap { $0 > 0 ? $0 : nil }
        return PTYState(isCanonical: canonical, isEchoEnabled: echo, foregroundProcessGroup: fg)
    }
}

/// Inspects a live pseudo-terminal file descriptor and child process via Darwin POSIX calls.
public enum PTYInspector {
    /// Reads `tcgetattr` and `tcgetpgrp` from an open primary or secondary pty descriptor.
    /// The caller owns `ptyFD` and is responsible for closing it.
    public static func inspect(ptyFD: Int32) -> PTYState? {
        guard ptyFD >= 0 else { return nil }
        var tio = termios()
        guard tcgetattr(ptyFD, &tio) == 0 else { return nil }
        let fg = tcgetpgrp(ptyFD)
        return PTYState.from(lflag: tio.c_lflag, foregroundPGID: fg > 0 ? fg : nil)
    }

    /// Queries the kernel for the current working directory of `pid` using `proc_pidinfo`.
    public static func currentWorkingDirectory(pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let written = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard written == size else { return nil }
        let path = withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                String(cString: cstr)
            }
        }
        return path.isEmpty ? nil : path
    }

    /// Sets `FD_CLOEXEC` on every currently-open file descriptor `>= minFD` so a forked login
    /// shell cannot inherit the host app's control sockets (which would otherwise hold client
    /// connections open past `close()` and keep the listening socket bound).
    @discardableResult
    public static func markOpenDescriptorsCloseOnExec(from minFD: Int32 = 3) -> Int {
        var updated = 0
        guard let dir = opendir("/dev/fd") else { return 0 }
        let dirFD = dirfd(dir)
        defer { closedir(dir) }
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            guard let fd = Int32(name), fd >= minFD, fd != dirFD else { continue }
            let flags = fcntl(fd, F_GETFD)
            guard flags >= 0, (flags & FD_CLOEXEC) == 0 else { continue }
            if fcntl(fd, F_SETFD, flags | FD_CLOEXEC) == 0 {
                updated += 1
            }
        }
        return updated
    }
}
