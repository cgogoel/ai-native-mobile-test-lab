import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#endif

extension Driver {
    /// bot.dev's local models: https://bot.dev/local. Its command loads a model and serves it on this Mac.
    public static let botdev = Driver(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!, name: "bot.dev", kind: .openAICompatible, baseURL: "http://127.0.0.1:8080/v1")
    public var isBotdev: Bool { id == Self.botdev.id }
}

/// Loads and unloads a bot.dev model by running its own command. Whether it's ready is asked of its server,
/// not read from what the command prints, because that's meant for people and changes between versions.
@MainActor @Observable public final class LocalServer {
    public enum State: Equatable, Sendable { case notInstalled, off, loading, on(String), unloading, failed(String) }
    public private(set) var state: State = .off { didSet { changed?() } }
    @ObservationIgnored var changed: (() -> Void)?
    /// What the command printed last.
    public private(set) var output = ""
    /// Whether the model that's on offered to call a tool when asked. nil: not tried.
    public private(set) var callsTools: Bool?
    public private(set) var started: Date?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var driver = Driver.botdev
    @ObservationIgnored private let folders: [String]
    @ObservationIgnored private let settle: TimeInterval
    /// Loading can start with a download of many gigabytes, so there's no time limit. It ends when the command does.
    public init(folders: [String]? = nil, settle: TimeInterval = 20) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.folders = folders ?? [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        self.settle = settle
    }

    public var command: String? {
        for f in folders { for n in ["botdev", "botdev-local"] where FileManager.default.isExecutableFile(atPath: f + "/" + n) { return f + "/" + n } }
        return nil
    }
    public var isBusy: Bool { state == .loading || state == .unloading }

    /// The sizes its command knows, by the memory of the Mac they're made for.
    nonisolated public static func sizes(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> [Int] {
        [16, 24, 32, 48, 64, 128, 256, 512].filter { UInt64($0) << 30 <= memory + (1 << 30) }
    }
    nonisolated static func arguments(size: Int?, port: Int, preview: Bool = false) -> [String] {
        ["run"] + (size.map { ["\($0)gb"] } ?? []) + (port == 8080 ? [] : ["--port", String(port)]) + (preview ? ["--dry-run"] : [])
    }
    nonisolated static func port(_ d: Driver) -> Int { URLComponents(string: d.baseURL)?.port ?? 8080 }
    nonisolated static func isHere(_ d: Driver) -> Bool { ["127.0.0.1", "localhost", "::1", "[::1]"].contains(URLComponents(string: d.baseURL)?.host ?? "") }

    /// Without colours and progress bars: the last thing written on each line.
    nonisolated static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression).replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n").map { $0.components(separatedBy: "\r").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "" }.joined(separator: "\n")
    }
    private func environment() -> [String: String] {
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = (folders + [e["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        e["NO_COLOR"] = "1"; e["TERM"] = "dumb"; e["BOTDEV_LOCAL_NONINTERACTIVE"] = "1"
        return e
    }

    /// Asks the server what it has, without starting anything.
    public func refresh(_ d: Driver) async {
        driver = d
        guard !isBusy else { return }
        if case .success(let m) = await AgentRunner.models(d, apiKey: "local") { if !isBusy { state = .on(m[0]) } }
        else if isBusy { return }
        else if command == nil { state = .notInstalled }
        else if case .failed = state {} else { state = .off; callsTools = nil }
    }
    /// What loading would do: the model, and how much it has to download.
    public func preview(size: Int?, _ d: Driver) async -> String {
        guard let command else { return "The botdev command isn't installed." }
        let r = await runProcess("/usr/bin/env", environment().filter { ["PATH", "NO_COLOR", "TERM", "BOTDEV_LOCAL_NONINTERACTIVE"].contains($0.key) }.map { "\($0.key)=\($0.value)" } + [command] + Self.arguments(size: size, port: Self.port(d), preview: true), timeout: 60)
        let t = Self.plain(r.text + "\n" + r.error).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "It gave no plan (exit code \(r.status))." : String(t.suffix(4000))
    }

    public func load(size: Int?, _ d: Driver) async {
        driver = d
        guard !isBusy else { return }
        guard Self.isHere(d) else { state = .failed("\(d.name)'s address isn't on this Mac, so it can't be loaded from here."); return }
        guard let command else { state = .notInstalled; return }
        if case .success(let m) = await AgentRunner.models(d, apiKey: "local") { state = .on(m[0]); return }
        guard !isBusy else { return }
        state = .loading; output = ""; callsTools = nil; started = Date()
        let p = Process(), out = Pipe(), raw = Locked("")
        p.executableURL = URL(fileURLWithPath: command); p.arguments = Self.arguments(size: size, port: Self.port(d)); p.environment = environment()
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = out
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { raw.with { $0 = String(($0 + String(decoding: d, as: UTF8.self)).suffix(30_000)) } }
        }
        do { try p.run() } catch { state = .failed(error.localizedDescription); return }
        process = p
        func show() { output = String(Self.plain(raw.with { $0 }).split(separator: "\n").suffix(14).joined(separator: "\n")) }
        while process === p {
            show()
            if state == .loading, case .success(let m) = await AgentRunner.models(d, apiKey: "local") {
                if state == .loading { state = .on(m[0]); Task { await self.tryTools(m[0]) } }
            }
            if !p.isRunning {
                process = nil
                try? await Task.sleep(nanoseconds: 300_000_000)   // its last words can arrive after it ends
                show()
                if state == .loading { state = .failed(output.isEmpty ? "botdev stopped without saying why." : "botdev stopped before the model was ready.") }
                else if state != .unloading { state = .off; callsTools = nil }
                return
            }
            try? await Task.sleep(nanoseconds: state == .loading ? 1_000_000_000 : 3_000_000_000)
        }
    }
    /// Driving a phone needs a model that calls tools. This asks for one harmless call.
    private func tryTools(_ name: String) async {
        var d = driver; d.model = name
        let ok = await AgentRunner.callsTools(d, apiKey: "local")
        if state == .on(name) { callsTools = ok }
    }

    /// Same as pressing Control-C in its window. If it was started somewhere else, asks botdev to stop it.
    public func unload() async {
        guard state != .unloading else { return }
        state = .unloading
        if let p = process, p.isRunning {
            Self.interrupt(p)
            let end = Date().addingTimeInterval(settle)
            while p.isRunning, Date() < end { try? await Task.sleep(nanoseconds: 200_000_000) }
            if p.isRunning { p.terminate(); try? await Task.sleep(nanoseconds: 1_500_000_000) }
            process = nil
        } else if let command { _ = await runProcess(command, ["stop"], timeout: 60) }
        for _ in 0..<5 {
            guard case .success = await AgentRunner.models(driver, apiKey: "local") else { state = .off; callsTools = nil; return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        state = .failed("The model is still loaded. If you started it in a Terminal window, press Control-C there.")
    }
    /// For when the app closes: a model this app loaded shouldn't keep the Mac's memory.
    public func quit() { if let p = process, p.isRunning { Self.interrupt(p) } }

    private nonisolated static func interrupt(_ p: Process) {
        let id = p.processIdentifier
        // Control-C reaches everything a command started, not only the command
        if getpgid(id) == id { kill(-id, SIGINT) } else { p.interrupt() }
    }
}

extension AgentRunner {
    static func callsTools(_ d: Driver, apiKey: String?) async -> Bool {
        guard let u = URL(string: d.baseURL.trimmingCharacters(in: ["/"]) + "/chat/completions") else { return false }
        let tool = Tool(name: "press_button", description: "Presses the named button.", schema: JSONValue.parse(#"{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}"#)!)
        let body = JSONValue.object(["model": .string(d.model), "stream": .bool(true), "tools": .array([toolSpec(tool)]),
                                     "messages": .array([.object(["role": .string("user"), "content": .string("Use the tool to press the button named OK.")])])])
        var r = URLRequest(url: u, timeoutInterval: 180)
        r.httpMethod = "POST"; r.httpBody = Data(body.line.utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer \(apiKey ?? "local")", forHTTPHeaderField: "Authorization")
        return ((try? await ChatStream.reply(to: r) { _ in })?.calls.first?.name) == "press_button"
    }
}
