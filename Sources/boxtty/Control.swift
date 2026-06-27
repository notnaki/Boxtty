import Foundation

let boxttySocketPath = FileManager.default.homeDirectoryForCurrentUser.path + "/.config/boxtty/control.sock"

/// Send one verb+args to the running app's control socket, return its JSON reply.
@discardableResult
func controlSend(_ verb: String, _ args: [String: String]) -> [String: Any] {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return ["ok": false, "error": "socket failed"] }
    defer { close(fd) }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: 104) { strncpy($0, boxttySocketPath, 103) }
    }
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    let ok = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
    }
    guard ok == 0 else { return ["ok": false, "error": "app not running"] }

    guard var payload = try? JSONSerialization.data(withJSONObject: ["verb": verb, "args": args]) else {
        return ["ok": false, "error": "encode failed"]
    }
    payload.append(0x0A)
    payload.withUnsafeBytes { _ = write(fd, $0.baseAddress, payload.count) }

    var data = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        data.append(contentsOf: buf[0..<n])
        if data.last == 0x0A { break }
    }
    return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? ["ok": false, "error": "bad reply"]
}
