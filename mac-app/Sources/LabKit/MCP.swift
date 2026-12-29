import Foundation

public struct LabError: LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct ToolResult: Sendable {
    public var text = ""
    public var images: [Data] = []
    public var structured: JSONValue?
    public var isError = false
    public init(text: String = "", images: [Data] = [], structured: JSONValue? = nil, isError: Bool = false) {
        self.text = text; self.images = images; self.structured = structured; self.isError = isError
    }
    /// The tool's return value. FastMCP wraps lists and plain values in {"result": ...}.
    public var value: JSONValue? {
        if let s = structured { return s.object?.count == 1 ? s["result"] ?? s : s }
        return JSONValue.parse(text)
    }
}

public struct Tool: Equatable, Sendable {
    public var name: String, description: String
    public var schema: JSONValue
}

/// Talks to lab-mcp on the box. Every check and limit lives there, so the app and any
/// model driving a test are held to the same rules.
///
/// If the connection drops, the next call opens a new one, so a Wi-Fi blip doesn't end a test.
public actor LabTools {
    private struct Dropped: Error { var why: String, sent: Bool }

    private let transport: Transport
    private let patience: [Double]
    private var channel: LineChannel
    private var next = 0, generation = 0
    private var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var dropped: String?
    private var closing = false
    private var reader: Task<Void, Never>?
    private var reopening: Task<Void, Error>?
    private var onReconnect: (@Sendable (String) -> Void)?

    /// `patience`: seconds to wait before each try at getting a lost connection back.
    public init(_ transport: Transport, patience: [Double] = [0.5, 2, 5, 10, 15, 30]) async throws {
        self.transport = transport; self.patience = patience
        channel = try transport.open("lab-mcp", as: .lab)
        do { try await greet() } catch let d as Dropped { throw LabError(d.why) }
    }
    /// Called with the reason each time a lost connection has been replaced.
    public func notifyReconnect(_ f: @escaping @Sendable (String) -> Void) { onReconnect = f }

    private func greet() async throws {
        generation += 1; dropped = nil
        let lines = channel.lines, mine = generation
        reader = Task { [weak self] in
            for await line in lines { await self?.receive(line) }
            await self?.ended(mine)
        }
        _ = try await request("initialize", .object([
            "protocolVersion": .string("2025-06-18"), "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("TestLab"), "version": .string("0.1")])]))
        channel.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
    }

    private func receive(_ line: String) {
        guard let j = JSONValue.parse(line), let id = j["id"]?.int, let c = waiting.removeValue(forKey: id) else { return }
        if let e = j["error"] { c.resume(throwing: LabError(e["message"]?.string ?? "lab-mcp error")) }
        else { c.resume(returning: j["result"] ?? .null) }
    }
    private func ended(_ which: Int) {
        guard which == generation, dropped == nil else { return }
        let why = Self.reason(channel.errorText)
        dropped = why
        waiting.values.forEach { $0.resume(throwing: Dropped(why: why, sent: true)) }
        waiting = [:]
    }
    /// What ended the connection. lab-mcp's own progress lines share this channel and aren't a reason.
    static func reason(_ stderr: String) -> String {
        let said = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty && !$0.hasPrefix("Processing request of type") && !$0.contains(" INFO ") }
        return said.map { "The connection to the box closed: \($0)" } ?? "The connection to the box dropped."
    }
    private func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        if let dropped { throw Dropped(why: dropped, sent: false) }
        next += 1
        let id = next
        return try await withCheckedThrowingContinuation { c in
            waiting[id] = c
            channel.send(JSONValue.object(["jsonrpc": .string("2.0"), "id": .number(Double(id)),
                                           "method": .string(method), "params": params]).line)
        }
    }

    private func reopen(_ why: String) async throws {
        if closing { throw LabError(why) }
        if let r = reopening { return try await r.value }   // another call is already on it
        guard dropped != nil else { return }                // and already done
        let r = Task {
            var last = why
            for wait in patience {
                try await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                if closing { break }
                do {
                    channel = try transport.open("lab-mcp", as: .lab)
                    try await greet()
                    onReconnect?(why); return
                } catch let d as Dropped { last = d.why } catch let e as LabError { last = e.message }
            }
            if dropped == nil { dropped = last }
            throw LabError(last + " It couldn't be opened again.")
        }
        reopening = r
        defer { reopening = nil }
        try await withTaskCancellationHandler { try await r.value } onCancel: { r.cancel() }
    }

    /// Tools that change nothing on the phone, so they can simply be asked again.
    static let repeatable: Set<String> = ["list_phones", "list_apps", "ensure_app", "list_runs", "capture_status", "check_phone", "start_phone",
        "screenshot", "screenshot_marked", "ui_tree", "web_page", "web_links", "wait", "analyse_run", "app_file_overview", "app_file_code", "app_file_search", "app_file_read", "read_run_file", "write_summary"]

    /// A request that survives a dropped connection. nil: it was sent, and it isn't known whether it was done.
    private func steady(_ method: String, _ params: JSONValue, repeatable: Bool) async throws -> JSONValue? {
        for _ in 0..<3 {
            do { return try await request(method, params) } catch let d as Dropped {
                try await reopen(d.why)
                if d.sent, !repeatable { return nil }
            }
        }
        throw LabError("The connection to the box keeps dropping.")
    }

    public func tools() async throws -> [Tool] {
        let r = try await steady("tools/list", .object([:]), repeatable: true) ?? .null
        return (r["tools"]?.array ?? []).compactMap {
            guard let n = $0["name"]?.string else { return nil }
            return Tool(name: n, description: $0["description"]?.string ?? "", schema: $0["inputSchema"] ?? .object(["type": .string("object")]))
        }
    }
    /// Tool failures come back as a result with isError, so a model can read them and adapt.
    public func call(_ name: String, _ arguments: [String: JSONValue] = [:]) async throws -> ToolResult {
        guard let r = try await steady("tools/call", .object(["name": .string(name), "arguments": .object(arguments)]),
                                       repeatable: Self.repeatable.contains(name)) else {
            return ToolResult(text: "The connection to the box dropped during \(name) and is back. It isn't known whether the step was done: "
                              + "look at the screen before trying it again.", isError: true)
        }
        var out = ToolResult(structured: r["structuredContent"], isError: r["isError"]?.bool ?? false)
        for c in r["content"]?.array ?? [] {
            if let t = c["text"]?.string { out.text += (out.text.isEmpty ? "" : "\n") + t }
            if c["type"]?.string == "image", let d = c["data"]?.string.flatMap({ Data(base64Encoded: $0) }) { out.images.append(d) }
        }
        return out
    }
    /// For the app's own calls: a failure is an error.
    @discardableResult public func need(_ name: String, _ arguments: [String: JSONValue] = [:]) async throws -> ToolResult {
        let r = try await call(name, arguments)
        if r.isError { throw LabError(r.text.replacingOccurrences(of: "Error executing tool \(name): ", with: "")) }
        return r
    }
    public func close() { closing = true; channel.close(); reader?.cancel() }
}
