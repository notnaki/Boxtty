import Foundation

final class ControlServer: @unchecked Sendable {
    static var socketPath: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.config/boxtty/control.sock"
    }
    private var fd: Int32 = -1
    private let queue = DispatchQueue(label: "boxtty.control", qos: .utility)
    var handler: ((String, [String: String]) async -> [String: Any])?

    func start() {
        let path = ControlServer.socketPath
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dst in strncpy(dst, path, 103) }
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) }
        }
        guard bound == 0 else { close(fd); fd = -1; return }
        listen(fd, 8)
        queue.async { [weak self] in self?.acceptLoop() }
    }

    private func acceptLoop() {
        while fd >= 0 {
            let conn = accept(fd, nil, nil)
            if conn < 0 { break }
            handle(conn)
        }
    }

    private func handle(_ conn: Int32) {
        defer { close(conn) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(conn, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
            if data.last == 0x0A { break }
        }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let verb = obj["verb"] as? String ?? ""
        let args = (obj["args"] as? [String: String]) ?? [:]
        let sem = DispatchSemaphore(value: 0)
        var response: [String: Any] = ["ok": false, "error": "no handler"]
        Task { @MainActor in
            if let h = self.handler { response = await h(verb, args) }
            sem.signal()
        }
        sem.wait()
        if var out = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]) {
            out.append(0x0A)
            out.withUnsafeBytes { _ = write(conn, $0.baseAddress, out.count) }
        }
    }
}
