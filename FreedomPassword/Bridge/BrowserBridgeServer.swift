import Darwin
import Foundation
import FreedomCore
import os
import Security

/// Local socket the `FreedomPasswordBridge` helper connects to (one line of JSON per request and per answer).
/// Only a process signed as our helper by our team gets an answer; anything else is disconnected at once.
nonisolated final class BrowserBridgeServer: @unchecked Sendable {
    private let path = BrowserBridge.socketPath
    private let respond: @Sendable (Data) async -> Data
    private let queue = DispatchQueue(label: "com.samuelrodrigues.FreedomPassword.bridge", attributes: .concurrent)
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var source: DispatchSourceRead?

    /// `respond` gets a request line (JSON) and returns the answer line.
    init(respond: @escaping @Sendable (Data) async -> Data) {
        self.respond = respond
    }

    var isRunning: Bool { lock.withLock { listener >= 0 } }

    func start() {
        guard !isRunning else { return }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            Log.app.error("Chrome bridge: socket path too long")
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            Log.app.error("Chrome bridge: could not listen (\(errno, privacy: .public))")
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptOne(fd) }
        source.setCancelHandler { close(fd) }
        lock.withLock {
            listener = fd
            self.source = source
        }
        source.resume()
    }

    func stop() {
        let source = lock.withLock { () -> DispatchSourceRead? in
            defer { self.source = nil; listener = -1 }
            return self.source
        }
        source?.cancel()
        unlink(path)
    }

    // MARK: - Connections

    private func acceptOne(_ listener: Int32) {
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return }
        guard Self.isOurHelper(client) else {
            Log.app.error("Chrome bridge: refused a connection from an unknown process")
            close(client)
            return
        }
        guard Self.helperWasStartedByABrowser(client) else {
            Log.app.error("Chrome bridge: refused the helper started by a program that is not a browser")
            close(client)
            return
        }
        queue.async { [weak self] in self?.serve(client) }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(client, &chunk, chunk.count)
            guard count > 0 else { return }
            buffer.append(contentsOf: chunk[0..<count])
            guard buffer.count <= BrowserBridge.maximumMessageSize * 2 else { return }
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                let answer = wait(for: line)
                var output = answer
                output.append(0x0A)
                let written = output.withUnsafeBytes { write(client, $0.baseAddress, output.count) }
                guard written == output.count else { return }
            }
        }
    }

    /// Runs the async handler from this plain thread (not the cooperative pool), one request at a time.
    private func wait(for line: Data) -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        let respond = respond
        Task {
            box.value = await respond(line)
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }

    private final class ResultBox: @unchecked Sendable {
        var value = Data()
    }

    /// The helper's parent process (Chrome starts native-messaging hosts itself) must be a browser signed by its
    /// maker. Stops any other local program from running the helper to talk to the app.
    static func helperWasStartedByABrowser(_ socket: Int32) -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugBridgeAnyParent") { return true }
        #endif
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return false }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let parent = pid_t(info.pbi_ppid)
        guard parent > 1 else { return false }
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: parent] as CFDictionary, [], &code)
                == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(BrowserBridge.browserRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// The peer's code signature must be our helper's (identifier + team), checked through its audit token.
    static func isOurHelper(_ socket: Int32) -> Bool {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return false }
        let tokenData = Data(bytes: &token, count: Int(length))
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: tokenData] as CFDictionary, [], &code)
                == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(BrowserBridge.helperRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}

/// Registers the helper with Chrome (and Brave, Edge, Arc): a small JSON file per browser saying where the
/// helper is and that only our extension may start it. Removed when the setting is turned off.
enum BrowserHostRegistration {
    static let browserFolders = [
        "Google/Chrome", "BraveSoftware/Brave-Browser", "Microsoft Edge", "Arc/User Data",
    ]

    static var helperURL: URL {
        Bundle.main.bundleURL.appending(path: "Contents/MacOS/FreedomPasswordBridge")
    }

    static func manifest() throws -> Data {
        let object: [String: Any] = [
            "name": BrowserBridge.hostName,
            "description": "Freedom Password",
            "path": helperURL.path,
            "type": "stdio",
            "allowed_origins": BrowserBridge.extensionIDs.sorted().map { "chrome-extension://\($0)/" },
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Browsers on this Mac (their profile folder exists).
    static var installedBrowsers: [URL] {
        browserFolders.map { support.appending(path: $0, directoryHint: .isDirectory) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Debug copies run from `build/` and would point the browsers at themselves (and open themselves for the
    /// extension instead of the installed app): they touch the browser registration only with
    /// `-debugRegisterBrowserHost YES`.
    private static var mayRegister: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "debugRegisterBrowserHost")
        #else
        true
        #endif
    }

    static func register() {
        guard mayRegister, let data = try? manifest() else { return }
        for browser in installedBrowsers {
            let folder = browser.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appending(path: "\(BrowserBridge.hostName).json"), options: .atomic)
        }
    }

    static func unregister() {
        guard mayRegister else { return }
        for browser in installedBrowsers {
            try? FileManager.default.removeItem(
                at: browser.appending(path: "NativeMessagingHosts/\(BrowserBridge.hostName).json"))
        }
    }
}
