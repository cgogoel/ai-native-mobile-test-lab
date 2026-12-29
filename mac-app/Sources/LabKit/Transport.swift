import Foundation

/// The box has two accounts. The agents' account can't use sudo, by design.
public enum BoxUser: String, Sendable { case admin, lab }

public struct CommandResult: Sendable {
    public var status: Int32
    public var data: Data
    public var error: String
    public var text: String { String(decoding: data, as: UTF8.self) }
    public var ok: Bool { status == 0 }
    public init(status: Int32, data: Data = Data(), error: String = "") {
        self.status = status; self.data = data; self.error = error
    }
}

/// A running command that talks in lines.
public protocol LineChannel: AnyObject, Sendable {
    var lines: AsyncStream<String> { get }
    func send(_ line: String)
    /// Close its input. lab-setup treats this as cancel and cleans up after itself.
    func close()
    func terminate()
    var errorText: String { get }
}

public protocol Transport: Sendable {
    func run(_ command: String, as user: BoxUser, input: String?, timeout: TimeInterval) async -> CommandResult
    func open(_ command: String, as user: BoxUser) throws -> LineChannel
    /// Copy one capture folder from the box into `destination`.
    func fetchRun(_ folder: String, to destination: URL) async -> CommandResult
    /// Run a command with a local file as its standard input.
    func send(_ file: URL, to command: String, as user: BoxUser) async -> CommandResult
    /// What to type in a terminal to run something interactive on the box.
    func terminalCommand(_ command: String, as user: BoxUser) -> String
}

public extension Transport {
    func run(_ command: String, as user: BoxUser = .lab) async -> CommandResult {
        await run(command, as: user, input: nil, timeout: 60)
    }
}

/// Quote one argument for the box's shell.
public func shellQuote(_ s: String) -> String {
    if !s.isEmpty, s.range(of: "^[A-Za-z0-9_@%+=:,./-]+$", options: .regularExpression) != nil { return s }
    return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

public struct BoxConnection: Codable, Equatable, Sendable {
    public var host: String
    public var adminUser: String
    public var labUser: String
    public init(host: String = "", adminUser: String = "", labUser: String = "claude") {
        self.host = host; self.adminUser = adminUser; self.labUser = labUser
    }

    /// These end up on ssh's command line, so only plain names are allowed: nothing that
    /// could be read as an option.
    public var problem: String? {
        let name = "^[A-Za-z0-9_][A-Za-z0-9_.-]*$"
        func bad(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) == nil }
        if bad(host, "^[A-Za-z0-9][A-Za-z0-9.:-]*$") { return "Enter the box's name or IP address." }
        if bad(adminUser, name) { return "Enter your user name on the box." }
        if bad(labUser, name) { return "Enter the agents' user name (usually claude)." }
        if adminUser == labUser { return "Your own user and the agents' user must be different." }
        return nil
    }
}

/// Runs work away from the window's thread.
public func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated) { try work() }.value
}
public func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await Task.detached(priority: .userInitiated) { work() }.value
}

final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ v: T) { value = v }
    @discardableResult func with<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&value) }
}

public final class ProcessChannel: LineChannel, @unchecked Sendable {
    public let lines: AsyncStream<String>
    private let process = Process()
    private let input = Pipe()
    private let err = Locked(Data())
    public var errorText: String { String(decoding: err.with { $0 }, as: UTF8.self) }

    public init(_ executable: String, _ arguments: [String]) throws {
        signal(SIGPIPE, SIG_IGN)
        let out = Pipe(), errPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = out
        process.standardError = errPipe
        let (stream, cont) = AsyncStream<String>.makeStream()
        lines = stream
        let buffer = Locked(Data())
        out.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            let ready: [String] = buffer.with { b in
                b.append(chunk)
                var found: [String] = []
                while let nl = b.firstIndex(of: 10) {
                    found.append(String(decoding: b[b.startIndex..<nl], as: UTF8.self))
                    b = Data(b[b.index(after: nl)...])
                }
                if chunk.isEmpty, !b.isEmpty { found.append(String(decoding: b, as: UTF8.self)); b = Data() }
                return found
            }
            ready.forEach { cont.yield($0) }
            if chunk.isEmpty { h.readabilityHandler = nil; cont.finish() }
        }
        let err = self.err
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil } else { err.with { $0.append(chunk) } }
        }
        process.terminationHandler = { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                // Normally the pipe has closed by now and this does nothing
                let rest = buffer.with { b -> Data in defer { b = Data() }; return b }
                if !rest.isEmpty { cont.yield(String(decoding: rest, as: UTF8.self)) }
                cont.finish()
            }
        }
        try process.run()
    }

    // Writing blocks once the pipe is full, so it happens on its own queue, in order.
    private let writes = DispatchQueue(label: "testlab.writes")
    public func send(_ line: String) { writes.async { [input] in try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8)) } }
    public func close() { writes.async { [input] in try? input.fileHandleForWriting.close() } }
    public func terminate() { if process.isRunning { process.terminate() } }
}

/// Run a local program to the end and collect its output.
public func runProcess(_ executable: String, _ arguments: [String], input: String? = nil, inputFile: URL? = nil,
                       timeout: TimeInterval = 60) async -> CommandResult {
    signal(SIGPIPE, SIG_IGN)
    return await withCheckedContinuation { cont in
        DispatchQueue.global().async {
            let p = Process(), out = Pipe(), err = Pipe(), inp = Pipe()
            p.executableURL = URL(fileURLWithPath: executable)
            p.arguments = arguments
            p.standardOutput = out; p.standardError = err; p.standardInput = inp
            if let inputFile {
                do { p.standardInput = try FileHandle(forReadingFrom: inputFile) } catch {
                    cont.resume(returning: CommandResult(status: 1, error: error.localizedDescription)); return
                }
            }
            do { try p.run() } catch {
                cont.resume(returning: CommandResult(status: 127, error: error.localizedDescription)); return
            }
            let timedOut = Locked(false)
            let killer = DispatchWorkItem { if p.isRunning { timedOut.with { $0 = true }; p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            // Collect output as it comes. Once the program exits, don't wait long for its pipes to
            // close: ssh's shared connection can outlive the command and hold them open.
            let outData = Locked(Data()), errData = Locked(Data()), group = DispatchGroup()
            for (pipe, sink) in [(out, outData), (err, errData)] {
                group.enter()
                pipe.fileHandleForReading.readabilityHandler = { h in
                    let chunk = h.availableData
                    if chunk.isEmpty { h.readabilityHandler = nil; group.leave() } else { sink.with { $0.append(chunk) } }
                }
            }
            if let input { try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
            try? inp.fileHandleForWriting.close()
            p.waitUntilExit(); killer.cancel()
            _ = group.wait(timeout: .now() + 1)
            let data = outData.with { $0 }
            let late = timedOut.with { $0 }
            cont.resume(returning: CommandResult(status: late ? 124 : p.terminationStatus, data: data,
                error: late ? "Timed out after \(Int(timeout)) seconds" : String(decoding: errData.with { $0 }, as: UTF8.self)))
        }
    }
}

public struct SSHTransport: Transport {
    public let box: BoxConnection
    public init(_ box: BoxConnection) { self.box = box }

    // One shared connection per account keeps commands fast.
    private static let options = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
                                  "-o", "StrictHostKeyChecking=accept-new", "-o", "ControlMaster=auto",
                                  "-o", "ControlPath=~/.ssh/testlab-%C", "-o", "ControlPersist=120"]

    private func target(_ user: BoxUser) -> String { (user == .admin ? box.adminUser : box.labUser) + "@" + box.host }
    /// A login shell, so the lab user's own tools (frida, mitmproxy) are on PATH.
    private func wrap(_ command: String) -> String { "bash -lc " + shellQuote(command) }
    func arguments(_ command: String, _ user: BoxUser) -> [String] { ["-T"] + Self.options + [target(user), wrap(command)] }

    public func run(_ command: String, as user: BoxUser, input: String?, timeout: TimeInterval) async -> CommandResult {
        await runProcess("/usr/bin/ssh", arguments(command, user), input: input, timeout: timeout)
    }
    public func open(_ command: String, as user: BoxUser) throws -> LineChannel {
        // The phone tools get a connection of their own. On the shared one, whatever ends it for one
        // command ends a running test too, and ssh doesn't say why.
        let own = command == "lab-mcp" ? ["-o", "ControlMaster=no", "-o", "ControlPath=none"] : []
        return try ProcessChannel("/usr/bin/ssh", own + arguments(command, user))
    }
    public func fetchRun(_ folder: String, to destination: URL) async -> CommandResult {
        guard isRunFolder(folder) else { return CommandResult(status: 1, error: "Not a capture folder: \(folder)") }
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        return await runProcess("/usr/bin/scp", ["-r", "-q"] + Self.options
            + [target(.lab) + ":lab/captures/" + folder + "/.", destination.path], timeout: 900)
    }
    public func send(_ file: URL, to command: String, as user: BoxUser) async -> CommandResult {
        await runProcess("/usr/bin/ssh", arguments(command, user), inputFile: file, timeout: 900)
    }
    public func terminalCommand(_ command: String, as user: BoxUser) -> String {
        "ssh -t \(target(user)) \(shellQuote(command))"
    }
}

/// Folder names capturectl makes: 20261222-101500-pixel-label
public func isRunFolder(_ s: String) -> Bool {
    s.range(of: "^[0-9]{8}-[0-9]{6}-[A-Za-z0-9._-]+$", options: .regularExpression) != nil && !s.contains("..")
}
