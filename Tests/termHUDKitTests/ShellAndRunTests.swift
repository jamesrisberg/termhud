import Foundation
import XCTest
import termHUDKit

final class ShellAndRunTests: XCTestCase {
    func testResolveShellPrefersConfiguredThenEnvThenPasswdThenFallback() {
        let valid: Set<String> = ["/opt/homebrew/bin/fish", "/bin/bash", "/bin/zsh"]
        let check: (String) -> Bool = { valid.contains($0) }

        XCTAssertEqual(
            ShellConfig.resolveShell(configured: "/opt/homebrew/bin/fish", environment: ["SHELL": "/bin/bash"], passwdShell: "/bin/zsh", isExecutable: check),
            "/opt/homebrew/bin/fish"
        )
        XCTAssertEqual(
            ShellConfig.resolveShell(configured: "/does/not/exist", environment: ["SHELL": "/bin/bash"], passwdShell: "/bin/zsh", isExecutable: check),
            "/bin/bash"
        )
        XCTAssertEqual(
            ShellConfig.resolveShell(configured: "", environment: [:], passwdShell: "/bin/zsh", isExecutable: check),
            "/bin/zsh"
        )
        XCTAssertEqual(
            ShellConfig.resolveShell(configured: "", environment: [:], passwdShell: nil, isExecutable: { _ in false }),
            "/bin/zsh"
        )
    }

    func testLoginExecNamePrefixesDash() {
        XCTAssertEqual(ShellConfig.loginExecName(for: "/bin/zsh"), "-zsh")
        XCTAssertEqual(ShellConfig.loginExecName(for: "/opt/homebrew/bin/fish"), "-fish")
    }

    func testBuildEnvironmentSetsTerminalDefaultsAndOmitsIsolationVars() {
        let env = ShellConfig.buildEnvironment(
            shell: "/bin/zsh",
            appVersion: "0.1.0",
            baseEnvironment: [
                "HOME": "/Users/tester",
                "USER": "tester",
                "TERMHUD_SOCKET": "secret-test",
                "HUD_NO_ANNOUNCE": "1",
            ]
        )
        XCTAssertTrue(env.contains("TERM=xterm-256color"))
        XCTAssertTrue(env.contains("COLORTERM=truecolor"))
        XCTAssertTrue(env.contains("TERM_PROGRAM=termHUD"))
        XCTAssertTrue(env.contains("TERM_PROGRAM_VERSION=0.1.0"))
        XCTAssertTrue(env.contains("SHELL=/bin/zsh"))
        XCTAssertTrue(env.contains("LANG=en_US.UTF-8"))
        XCTAssertTrue(env.contains("HOME=/Users/tester"))
        XCTAssertFalse(env.contains { $0.hasPrefix("TERMHUD_SOCKET=") })
        XCTAssertFalse(env.contains { $0.hasPrefix("HUD_NO_ANNOUNCE=") })
    }

    func testParseOSC7DirectoryAndAbbreviatingHome() {
        XCTAssertEqual(ShellConfig.parseOSC7Directory("file://MacBook.local/tmp/work%20dir"), "/tmp/work dir")
        XCTAssertEqual(ShellConfig.parseOSC7Directory("/tmp/plain"), "/tmp/plain")
        XCTAssertNil(ShellConfig.parseOSC7Directory("https://example.com/foo"))
        XCTAssertNil(ShellConfig.parseOSC7Directory(""))

        XCTAssertEqual(ShellConfig.abbreviatingHome("/Users/alice", home: "/Users/alice"), "~")
        XCTAssertEqual(ShellConfig.abbreviatingHome("/Users/alice/dev/termhud", home: "/Users/alice"), "~/dev/termhud")
        XCTAssertEqual(ShellConfig.abbreviatingHome("/tmp/work", home: "/Users/alice"), "/tmp/work")
    }

    func testRunCommandExecutesWhenShellIsForeground() throws {
        let prepared = try RunCommand.prepare("echo hello", shellIsForeground: true).get()
        XCTAssertTrue(prepared.executed)
        XCTAssertEqual(prepared.text, "echo hello")
        XCTAssertEqual(String(decoding: prepared.bytes, as: UTF8.self), "\u{05}\u{15}echo hello\r")
    }

    func testRunCommandTypesWithoutReturnWhenShellIsNotForeground() throws {
        let prepared = try RunCommand.prepare("echo hello", shellIsForeground: false).get()
        XCTAssertFalse(prepared.executed)
        XCTAssertEqual(String(decoding: prepared.bytes, as: UTF8.self), "echo hello")
    }

    func testRunCommandRefusesMultiLineAndEmptyAndNul() {
        XCTAssertEqual(RunCommand.prepare("", shellIsForeground: true), .failure(.empty))
        XCTAssertEqual(RunCommand.prepare("   \t  ", shellIsForeground: true), .failure(.empty))
        XCTAssertEqual(RunCommand.prepare("ls\npwd", shellIsForeground: true), .failure(.multiLine))
        XCTAssertEqual(RunCommand.prepare("ls\rpwd", shellIsForeground: true), .failure(.multiLine))
        XCTAssertEqual(RunCommand.prepare("ls\u{2028}pwd", shellIsForeground: false), .failure(.multiLine))
        XCTAssertEqual(RunCommand.prepare("ls\0pwd", shellIsForeground: true), .failure(.controlCharacter))
    }

    func testDropEdgeLayoutPlacesPanelAlongEachEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 640, height: 360)

        let top = DropEdgeLayout.frame(size: size, edge: .top, in: screen, margin: 12)
        XCTAssertEqual(top, CGRect(x: 400, y: 528, width: 640, height: 360))

        let bottom = DropEdgeLayout.frame(size: size, edge: .bottom, in: screen, margin: 12)
        XCTAssertEqual(bottom, CGRect(x: 400, y: 12, width: 640, height: 360))

        let left = DropEdgeLayout.frame(size: size, edge: .left, in: screen, margin: 12)
        XCTAssertEqual(left, CGRect(x: 12, y: 270, width: 640, height: 360))

        let right = DropEdgeLayout.frame(size: size, edge: .right, in: screen, margin: 12)
        XCTAssertEqual(right, CGRect(x: 788, y: 270, width: 640, height: 360))
    }
}
