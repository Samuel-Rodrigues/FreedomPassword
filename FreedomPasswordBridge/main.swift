import Darwin
import Foundation
import FreedomCore

// Chrome native-messaging host for the Freedom Password extension (docs/DESIGN.md §16.1).
// Chrome starts this helper and talks to it over stdin/stdout (length-prefixed JSON). Each message goes, unchanged,
// to the Freedom Password app over its local socket, and the app's answer comes back. The helper never opens the
// vault and keeps nothing: the app decides everything.

let appBundleID = "com.samuelrodrigues.FreedomPassword"

// Chrome passes the calling extension's origin; only ours is served (the host manifest already restricts it).
let origin = CommandLine.arguments.dropFirst().first { $0.hasPrefix("chrome-extension://") } ?? ""
let callerID = origin.dropFirst("chrome-extension://".count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
guard BrowserBridge.extensionIDs.contains(callerID) else { exit(1) }

func connectToApp() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array(BrowserBridge.socketPath.utf8)
    guard path.count < MemoryLayout.size(ofValue: address.sun_path) else {
        close(fd)
        return nil
    }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path)
        raw[path.count] = 0
    }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else {
        close(fd)
        return nil
    }
    return fd
}

/// Connects, opening the app in the background first if it is not running (up to 10 s).
func connectOrLaunch() -> Int32? {
    if let fd = connectToApp() { return fd }
    let open = Process()
    open.executableURL = URL(filePath: "/usr/bin/open")
    open.arguments = ["-g", "-b", appBundleID]
    try? open.run()
    open.waitUntilExit()
    for _ in 0..<40 {
        usleep(250_000)
        if let fd = connectToApp() { return fd }
    }
    return nil
}

func readExactly(_ fd: Int32, _ count: Int) -> Data? {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: max(count, 1))
    while data.count < count {
        let got = read(fd, &chunk, count - data.count)
        guard got > 0 else { return nil }
        data.append(contentsOf: chunk[0..<got])
    }
    return data
}

func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    var offset = 0
    while offset < data.count {
        let written = data[offset...].withUnsafeBytes { write(fd, $0.baseAddress, data.count - offset) }
        guard written > 0 else { return false }
        offset += written
    }
    return true
}

/// One answer line from the app.
func readLine(_ fd: Int32) -> Data? {
    var line = Data()
    var byte: UInt8 = 0
    while read(fd, &byte, 1) == 1 {
        if byte == 0x0A { return line }
        line.append(byte)
        if line.count > BrowserBridge.maximumMessageSize { return nil }
    }
    return nil
}

func reply(_ payload: Data) {
    guard let frame = try? NativeMessageFrame.encode(payload) else { return }
    _ = writeAll(STDOUT_FILENO, frame)
}

func unavailable(for payload: Data) -> Data {
    let id = (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["id"] as? Int ?? 0
    let response = BrowserBridge.Response.failure(id, BrowserBridge.appUnavailable)
    return (try? JSONEncoder().encode(response)) ?? Data()
}

var app: Int32?
while true {
    guard let header = readExactly(STDIN_FILENO, 4) else { exit(0) } // Chrome closed the port
    let length = Int(UInt32(header[0]) | UInt32(header[1]) << 8 | UInt32(header[2]) << 16 | UInt32(header[3]) << 24)
    guard length > 0, length <= BrowserBridge.maximumMessageSize, let payload = readExactly(STDIN_FILENO, length) else { exit(1) }
    // A request must be one JSON line for the socket.
    guard !payload.contains(0x0A) || (try? JSONSerialization.jsonObject(with: payload)) != nil else { exit(1) }
    let line = (try? JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: payload))) ?? payload

    if app == nil { app = connectOrLaunch() }
    guard let fd = app, writeAll(fd, line + Data([0x0A])), let answer = readLine(fd) else {
        if let fd = app { close(fd) }
        app = nil
        reply(unavailable(for: payload))
        continue
    }
    reply(answer)
}
