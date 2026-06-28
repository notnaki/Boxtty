import Foundation

/// Event hooks: when something happens (new mail), run the user's Lua script with the event in the
/// environment. The script drives the app back over the existing control socket via the `boxtty`
/// table, so no Lua needs to be embedded in the app — we just spawn the existing `boxtty` runner.
///
///   -- ~/.config/boxtty/hooks.lua
///   if os.getenv("BOXTTY_EVENT") == "message_received" then
///     local from = os.getenv("BOXTTY_FROM")
///     if from == "GitHub" then boxtty.archive(tonumber(os.getenv("BOXTTY_THREAD_ID"))) end
///   end
enum LuaHooks {
    static var hookPath: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/hooks.lua")
    }
    static var enabled: Bool { FileManager.default.fileExists(atPath: hookPath.path) }

    /// The `boxtty` CLI binary: shipped next to the app bundle (dist/boxtty), in ~/.config/boxtty, or on PATH.
    private static var binary: URL? {
        let fm = FileManager.default
        var c: [URL] = []
        c.append(Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("boxtty"))
        c.append(fm.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/boxtty"))
        c.append(URL(fileURLWithPath: "/opt/homebrew/bin/boxtty"))
        c.append(URL(fileURLWithPath: "/usr/local/bin/boxtty"))
        return c.first { fm.isExecutableFile(atPath: $0.path) }
    }

    static func fire(event: String, thread: MailThread, account: String?) {
        guard enabled, let bin = binary else { return }
        let p = Process()
        p.executableURL = bin
        p.arguments = ["run", hookPath.path]
        var env = ProcessInfo.processInfo.environment
        env["BOXTTY_EVENT"] = event
        env["BOXTTY_THREAD_ID"] = String(thread.id)
        env["BOXTTY_FROM"] = thread.sender
        env["BOXTTY_FROM_EMAIL"] = thread.fromEmail ?? ""
        env["BOXTTY_SUBJECT"] = thread.subject
        env["BOXTTY_ACCOUNT"] = account ?? ""
        p.environment = env
        p.standardOutput = nil; p.standardError = nil
        try? p.run()   // fire-and-forget; the child lives on after run() returns
    }
}
