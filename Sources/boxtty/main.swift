import Foundation

// ── boxtty CLI ──────────────────────────────────────────────────────────────
// Thin client for the running app's control socket, plus a Lua runner.
//   boxtty <verb> [id|folder] [--key value ...]
//   boxtty run [script.lua]        (defaults to ~/.config/boxtty/init.lua)

let commandHelp = """
boxtty — drive the running app over its control socket.

USAGE
  boxtty <command> [id|folder|query] [--key value ...]

READ
  list                      the current folder as a table
  unread                    inbox unread count
  count                     thread count in the current folder
  folders                   all folder names
  selected                  the currently open thread (if any)

ACT ON A THREAD <id>
  open <id>                 open in the reading pane (marks read)
  archive <id>              archive (remove from inbox)
  trash <id>                move to trash
  star <id>                 toggle star
  read <id>                 toggle read/unread
  snooze <id>               snooze until tomorrow
  unsnooze <id>             return from snoozed
  reply <id> / forward <id> open the composer prefilled

NAVIGATE & SEARCH
  select <folder>           inbox|starred|snoozed|sent|drafts|trash
  search <query>            filter (supports from: / is:unread / is:starred)
  reload                    re-pull from the source

PANES & UI (Vesta-style)
  split [id]                open a thread in a new reading pane (⌘D)
  panes                     list open panes + the focused one
  focus-pane <n>            focus pane n (⌘] cycles)
  close-pane                close the focused pane (⌘⇧W)
  notify <msg>              flash a toast in the app
  theme --accent <c> [--mode light|dark|system]   re-theme live

COMPOSE
  compose --to <a> [--subject <s>] [--body <b>]    open the composer
  send    --to <a> [--subject <s>] [--body <b>]    send now

SCRIPT
  run [script.lua]          run Lua (default ~/.config/boxtty/init.lua)
                            scripts get a boxtty.* table with all of the above

  gui | app                 open the Boxtty GUI (no args also opens it)
  help | commands           show this list
"""

func usage() -> Never {
    FileHandle.standardError.write(Data((commandHelp + "\n").utf8))
    exit(2)
}

/// Find Boxtty.app (the GUI is a separate target) and open it.
func launchGUI() -> Never {
    let fm = FileManager.default
    let exeDir = (CommandLine.arguments.first as NSString?)?
        .deletingLastPathComponent ?? "."
    var candidates = [
        ProcessInfo.processInfo.environment["BOXTTY_APP"],
        "dist/Boxtty.app", "Boxtty.app",
        exeDir + "/Boxtty.app", exeDir + "/../Boxtty.app",
        ".build-app/Build/Products/Debug/Boxtty.app",
        ".build-app/Build/Products/Release/Boxtty.app",
        (fm.homeDirectoryForCurrentUser.path) + "/Applications/Boxtty.app",
        "/Applications/Boxtty.app",
    ].compactMap { $0 }
    // also any DerivedData build of it
    candidates.append("\(fm.homeDirectoryForCurrentUser.path)/Library/Developer/Xcode/DerivedData")
    for path in candidates where path.hasSuffix(".app") && fm.fileExists(atPath: path) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [path]
        try? p.run(); p.waitUntilExit()
        exit(0)
    }
    fputs("boxtty: can't find Boxtty.app. Build it with ./build.sh (→ dist/Boxtty.app),\n        or set BOXTTY_APP=/path/to/Boxtty.app.\n", stderr)
    exit(1)
}

var argv = Array(CommandLine.arguments.dropFirst())
// No command → open the GUI (the app), which is what people expect.
guard let verb = argv.first else { launchGUI() }
argv.removeFirst()

if verb == "gui" || verb == "app" { launchGUI() }
if verb == "help" || verb == "commands" || verb == "-h" || verb == "--help" {
    print(commandHelp)
    exit(0)
}

// ── Lua ───────────────────────────────────────────────────────────────────
if verb == "run" {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let path = argv.first ?? (home + "/.config/boxtty/init.lua")
    exit(LuaRunner.run(path: path))
}

// ── plain control verb ──────────────────────────────────────────────────────
var args: [String: String] = [:]
var positional: [String] = []
var i = 0
while i < argv.count {
    let a = argv[i]
    if a.hasPrefix("--") {
        args[String(a.dropFirst(2))] = (i + 1 < argv.count) ? argv[i + 1] : ""
        i += 2
    } else { positional.append(a); i += 1 }
}
if let p = positional.first {
    switch verb {
    case "select":     args["folder"] = p
    case "search":     args["q"] = p
    case "notify":     args["msg"] = p
    case "focus-pane": args["n"] = p
    default:           args["id"] = p
    }
}

let obj = controlSend(verb, args)
if let ok = obj["ok"] as? Bool, !ok {
    fputs("boxtty: \(obj["error"] as? String ?? "error")\n", stderr); exit(1)
}
printReply(obj)

func printReply(_ obj: [String: Any]) {
    if let threads = obj["threads"] as? [[String: Any]] {
        if let f = obj["folder"] as? String { print("# \(f) — \(threads.count)") }
        for t in threads {
            let id = t["id"] as? Int ?? 0
            let unread = (t["unread"] as? Bool ?? false) ? "●" : " "
            let star = (t["starred"] as? Bool ?? false) ? "★" : " "
            let from = (t["from"] as? String ?? "").padding(toLength: 22, withPad: " ", startingAt: 0)
            print("\(unread)\(star) \(String(id).padding(toLength: 8, withPad: " ", startingAt: 0)) \(from) \(t["subject"] as? String ?? "")")
        }
    } else if let count = obj["count"] as? Int {
        print(count)
    } else if let folders = obj["folders"] as? [String] {
        print(folders.joined(separator: "\n"))
    } else {
        print("ok")
    }
}
