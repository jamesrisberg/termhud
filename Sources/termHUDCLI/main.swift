import Foundation
import HUDKit

// `termhud <command> [key=value ...]`: talks to termHUD's MacHUD control socket.
//
//   termhud hello
//   termhud run text="git status"
//   termhud new-session
//   termhud open-in
//   termhud panel toggle id=main
//   termhud settings set fontSize=14
//   termhud quit

let usage = """
usage: termhud <command> [key=value ...]
  hello | state | help | quit
  panel show|hide|toggle id=main
  panel frame id=main x= y= w= h=
  run text=<cmd>                     type a single-line command into the terminal and show the panel
  new-session                        end the running shell and start a fresh login shell
  open-in [app=<name|bundleID>]      open the shell's current directory in your terminal app
  settings get [key=]  |  settings set key=value ...  |  settings schema

Environment: TERMHUD_SOCKET picks the socket name (default termhud).

"""

var arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first, !["-h", "--help"].contains(command) else {
    FileHandle.standardError.write(Data(usage.utf8))
    exit(arguments.isEmpty ? 2 : 0)
}

let socketName = ProcessInfo.processInfo.environment["TERMHUD_SOCKET"].flatMap { $0.isEmpty ? nil : $0 } ?? "termhud"

switch command {
case "run", "new-session", "open-in":
    arguments = ["action", "name=\(command)"] + arguments.dropFirst()
case "settings" where arguments.count > 1 && ["get", "set", "schema"].contains(arguments[1]):
    // The sub-verb travels as `action=` so the router does not read a positional as a key.
    arguments[1] = "action=\(arguments[1])"
default:
    break
}

exit(HUDSocketClient.runCLI(path: HUDSocket.path(for: socketName), arguments: arguments, appName: "termhud"))
