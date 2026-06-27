import Foundation
import CLua

// ── Lua scripting ───────────────────────────────────────────────────────────
// Embeds Lua 5.4 in the CLI and exposes a `boxtty` table whose functions drive
// the running app over the control socket. So a script is just:
//
//   for _, t in ipairs(boxtty.list().threads) do
//     if t.from == "GitHub" then boxtty.archive(t.id) end
//   end
//
// Run with `boxtty run script.lua` (or `boxtty run` → ~/.config/boxtty/init.lua).

private let LUA_OK: Int32 = 0
private let LUA_MULTRET: Int32 = -1

// ── Swift→Lua value push ────────────────────────────────────────────────────
private func pushValue(_ L: OpaquePointer?, _ value: Any) {
    switch value {
    case let s as String:   _ = s.withCString { lua_pushstring(L, $0) }
    case let b as Bool:     lua_pushboolean(L, b ? 1 : 0)
    case let i as Int:      lua_pushinteger(L, lua_Integer(i))
    case let d as Double:   lua_pushnumber(L, d)
    case let arr as [Any]:
        lua_createtable(L, Int32(arr.count), 0)
        for (idx, el) in arr.enumerated() { pushValue(L, el); lua_seti(L, -2, lua_Integer(idx + 1)) }
    case let dict as [String: Any]:
        lua_createtable(L, 0, Int32(dict.count))
        for (k, v) in dict { pushValue(L, v); _ = k.withCString { lua_setfield(L, -2, $0) } }
    default: lua_pushnil(L)
    }
}

private func pushReply(_ L: OpaquePointer?, _ verb: String, _ args: [String: String]) -> Int32 {
    pushValue(L, controlSend(verb, args)); return 1
}
private func luaString(_ L: OpaquePointer?, _ idx: Int32) -> String {
    guard let p = luaL_checklstring(L, idx, nil) else { return "" }
    return String(cString: p)
}
private func luaInt(_ L: OpaquePointer?, _ idx: Int32) -> String { String(luaL_checkinteger(L, idx)) }

// ── boxtty.* functions (plain C function pointers — no captures) ─────────────
private func l_list(_ L: OpaquePointer?) -> Int32 { pushReply(L, "list", [:]) }
private func l_unread(_ L: OpaquePointer?) -> Int32 {
    lua_pushinteger(L, lua_Integer(controlSend("unread", [:])["count"] as? Int ?? 0)); return 1
}
private func l_folders(_ L: OpaquePointer?) -> Int32 { pushReply(L, "folders", [:]) }
private func l_reload(_ L: OpaquePointer?) -> Int32 { pushReply(L, "reload", [:]) }
private func l_select(_ L: OpaquePointer?) -> Int32 { pushReply(L, "select", ["folder": luaString(L, 1)]) }
private func l_open(_ L: OpaquePointer?) -> Int32 { pushReply(L, "open", ["id": luaInt(L, 1)]) }
private func l_archive(_ L: OpaquePointer?) -> Int32 { pushReply(L, "archive", ["id": luaInt(L, 1)]) }
private func l_trash(_ L: OpaquePointer?) -> Int32 { pushReply(L, "trash", ["id": luaInt(L, 1)]) }
private func l_star(_ L: OpaquePointer?) -> Int32 { pushReply(L, "star", ["id": luaInt(L, 1)]) }
private func l_read(_ L: OpaquePointer?) -> Int32 { pushReply(L, "read", ["id": luaInt(L, 1)]) }
private func l_snooze(_ L: OpaquePointer?) -> Int32 { pushReply(L, "snooze", ["id": luaInt(L, 1)]) }
private func l_unsnooze(_ L: OpaquePointer?) -> Int32 { pushReply(L, "unsnooze", ["id": luaInt(L, 1)]) }
private func l_reply(_ L: OpaquePointer?) -> Int32 { pushReply(L, "reply", ["id": luaInt(L, 1)]) }
private func l_forward(_ L: OpaquePointer?) -> Int32 { pushReply(L, "forward", ["id": luaInt(L, 1)]) }
private func l_search(_ L: OpaquePointer?) -> Int32 { pushReply(L, "search", ["q": luaString(L, 1)]) }
private func l_count(_ L: OpaquePointer?) -> Int32 {
    lua_pushinteger(L, lua_Integer(controlSend("count", [:])["count"] as? Int ?? 0)); return 1
}
private func l_selected(_ L: OpaquePointer?) -> Int32 { pushReply(L, "selected", [:]) }
private func l_split(_ L: OpaquePointer?) -> Int32 {
    // boxtty.split()  or  boxtty.split(id)
    if lua_type(L, 1) == 3 /* LUA_TNUMBER */ { return pushReply(L, "split", ["id": luaInt(L, 1)]) }
    return pushReply(L, "split", [:])
}
private func l_panes(_ L: OpaquePointer?) -> Int32 { pushReply(L, "panes", [:]) }
private func l_focus_pane(_ L: OpaquePointer?) -> Int32 { pushReply(L, "focus-pane", ["n": luaInt(L, 1)]) }
private func l_close_pane(_ L: OpaquePointer?) -> Int32 { pushReply(L, "close-pane", [:]) }
private func l_notify(_ L: OpaquePointer?) -> Int32 { pushReply(L, "notify", ["msg": luaString(L, 1)]) }
private func l_theme(_ L: OpaquePointer?) -> Int32 {
    func f(_ n: String) -> String {
        _ = n.withCString { lua_getfield(L, 1, $0) }
        let p = lua_tolstring(L, -1, nil); let v = p != nil ? String(cString: p!) : ""
        lua_settop(L, -2); return v
    }
    return pushReply(L, "theme", ["accent": f("accent"), "mode": f("mode")])
}
private func l_compose(_ L: OpaquePointer?) -> Int32 {
    func f(_ n: String) -> String {
        _ = n.withCString { lua_getfield(L, 1, $0) }
        let p = lua_tolstring(L, -1, nil); let v = p != nil ? String(cString: p!) : ""
        lua_settop(L, -2); return v
    }
    return pushReply(L, "compose", ["to": f("to"), "subject": f("subject"), "body": f("body")])
}
private func l_send(_ L: OpaquePointer?) -> Int32 {
    func f(_ n: String) -> String {
        _ = n.withCString { lua_getfield(L, 1, $0) }
        let p = lua_tolstring(L, -1, nil)
        let v = p != nil ? String(cString: p!) : ""
        lua_settop(L, -2)
        return v
    }
    return pushReply(L, "send", ["to": f("to"), "subject": f("subject"), "body": f("body")])
}

enum LuaRunner {
    static func run(path: String) -> Int32 {
        guard let L = luaL_newstate() else { fputs("lua: out of memory\n", stderr); return 1 }
        defer { lua_close(L) }
        luaL_openlibs(L)
        register(L)

        if luaL_loadfilex(L, path, nil) != LUA_OK || lua_pcallk(L, 0, LUA_MULTRET, 0, 0, nil) != LUA_OK {
            let p = lua_tolstring(L, -1, nil)
            fputs("lua: \(p != nil ? String(cString: p!) : "error")\n", stderr)
            return 1
        }
        return 0
    }

    private static func register(_ L: OpaquePointer?) {
        lua_createtable(L, 0, 26)
        func set(_ name: String, _ fn: @escaping @convention(c) (OpaquePointer?) -> Int32) {
            lua_pushcclosure(L, fn, 0)
            _ = name.withCString { lua_setfield(L, -2, $0) }
        }
        set("list", l_list);     set("unread", l_unread);   set("folders", l_folders)
        set("reload", l_reload); set("select", l_select);   set("open", l_open)
        set("archive", l_archive); set("trash", l_trash);   set("star", l_star)
        set("read", l_read);     set("snooze", l_snooze);   set("unsnooze", l_unsnooze)
        set("reply", l_reply);   set("forward", l_forward); set("search", l_search)
        set("count", l_count);   set("selected", l_selected); set("compose", l_compose)
        set("send", l_send)
        set("split", l_split);   set("panes", l_panes);     set("focus_pane", l_focus_pane)
        set("close_pane", l_close_pane); set("notify", l_notify); set("theme", l_theme)
        _ = "boxtty".withCString { lua_setglobal(L, $0) }
    }
}
