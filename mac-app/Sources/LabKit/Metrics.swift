import Foundation

/// What a piece of model work took. Token counts are what the server reported; nil means it didn't say, which isn't the same as none.
public struct Usage: Codable, Equatable, Sendable {
    /// Read for the first time, read again from a cache, and written to it. Every request sends the whole conversation again, so
    /// `read` grows with the number of steps.
    public var input: Int?, cacheRead: Int?, cacheWrite: Int?, output: Int?, thinking: Int?
    /// At list prices, as Claude Code works it out. A subscription isn't billed this way.
    public var dollars: Double?
    /// Time spent waiting for the model.
    public var modelSeconds: Double?
    public var requests = 0
    /// The version of Claude Code, or the size a local model runs at.
    public var about: String?
    public init() {}
    public var read: Int? { input.map { $0 + (cacheRead ?? 0) + (cacheWrite ?? 0) } }
    public static func + (a: Usage, b: Usage) -> Usage {
        func add(_ x: Int?, _ y: Int?) -> Int? { x == nil && y == nil ? nil : (x ?? 0) + (y ?? 0) }
        var u = Usage()
        u.input = add(a.input, b.input); u.cacheRead = add(a.cacheRead, b.cacheRead); u.cacheWrite = add(a.cacheWrite, b.cacheWrite)
        u.output = add(a.output, b.output); u.thinking = add(a.thinking, b.thinking)
        u.dollars = a.dollars == nil && b.dollars == nil ? nil : (a.dollars ?? 0) + (b.dollars ?? 0)
        u.modelSeconds = a.modelSeconds == nil && b.modelSeconds == nil ? nil : (a.modelSeconds ?? 0) + (b.modelSeconds ?? 0)
        u.requests = a.requests + b.requests; u.about = b.about ?? a.about
        return u
    }
}

public struct Metrics: Codable, Equatable, Sendable {
    public var usage = Usage()
    /// From the first request to the last answer, with tool calls.
    public var seconds = 0.0
    public var tools: [String: Int] = [:], toolErrors = 0
    /// Times the model had to correct an answer that couldn't be used.
    public var corrections = 0
    public var models: [String] = [], effort = ""
    public init() {}
    public var toolCalls: Int { tools.values.reduce(0, +) }
    mutating func note(_ e: AgentEvent) {
        switch e {
        case .usage(let u): usage = usage + u
        case .toolCall(let n, _): tools[n, default: 0] += 1
        case .toolResult(_, _, let bad): if bad { toolErrors += 1 }
        case .model(let m): if !models.contains(m) { models.append(m) }
        default: break
        }
    }
    public var summary: String {
        func n(_ v: Int?) -> String { v.map { $0 >= 10_000 ? "\($0 / 1000)k" : String($0) } ?? "?" }
        var p = ["\(Int(seconds) / 60) min \(Int(seconds) % 60) s", "\(n(usage.read)) tokens read, \(n(usage.output)) written"]
        if let d = usage.dollars { p.append(String(format: "$%.2f at list prices", d)) }
        if toolCalls > 0 { p.append("\(toolCalls) tool calls") }
        if corrections > 0 { p.append("\(corrections) correction\(corrections == 1 ? "" : "s")") }
        return p.joined(separator: " · ")
    }
}

extension Usage {
    /// From Claude Code's last message.
    static func claude(_ j: JSONValue, version: String?) -> Usage {
        var u = Usage(); u.about = version.map { "Claude Code \($0)" }
        // By model when it's there: that counts every model that took part
        let each = j["modelUsage"]?.object?.values.map { $0 } ?? []
        func sum(_ k: String) -> Int? { each.isEmpty ? nil : each.compactMap { $0[k]?.int }.reduce(0, +) }
        let one = j["usage"]
        u.input = sum("inputTokens") ?? one?["input_tokens"]?.int; u.output = sum("outputTokens") ?? one?["output_tokens"]?.int
        u.cacheRead = sum("cacheReadInputTokens") ?? one?["cache_read_input_tokens"]?.int; u.cacheWrite = sum("cacheCreationInputTokens") ?? one?["cache_creation_input_tokens"]?.int
        u.thinking = sum("thinkingTokens")
        u.dollars = j["total_cost_usd"]?.double; u.modelSeconds = j["duration_api_ms"]?.double.map { $0 / 1000 }; u.requests = j["num_turns"]?.int ?? 0
        return u
    }
    /// From an OpenAI-style server. Cached tokens are part of its prompt count.
    static func openAI(_ j: JSONValue?) -> Usage {
        var u = Usage(); u.requests = 1
        guard let j, let p = j["prompt_tokens"]?.int else { return u }
        let c = j["prompt_tokens_details"]?["cached_tokens"]?.int
        u.input = p - (c ?? 0); u.cacheRead = c; u.output = j["completion_tokens"]?.int; u.thinking = j["completion_tokens_details"]?["reasoning_tokens"]?.int
        return u
    }
}
