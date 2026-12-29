import Foundation

/// The other side of docs/setup-protocol.md.
public struct SetupQuestion: Equatable, Sendable {
    public enum Kind: String, Sendable { case `continue`, confirm, choice, text, password, terminal }
    public struct Option: Equatable, Identifiable, Sendable { public var id: String; public var label: String }
    public var id: Int
    public var kind: Kind
    public var text = "", yes = "Yes", no = "No", initial = "", user = "", command = ""
    public var options: [Option] = []
    public var retry = false
}

public struct SetupResult: Equatable, Sendable {
    public var ok: Bool
    public var reason: String?, message: String?, result: String?
}

public enum SetupEvent: Equatable, Sendable {
    case heading(String), say(String), hint(String), notice(String), log(String)
    case steps(String, [String])
    case qr(purpose: String, data: String, fallback: String)
    case waiting(String, skippable: Bool)
    case waited(Bool)
    case ask(SetupQuestion)
    case status(LabStatus)
    case done(SetupResult)

    /// nil for anything unknown, which the protocol says to ignore.
    public static func parse(_ line: String) -> SetupEvent? {
        guard let j = JSONValue.parse(line), let event = j["event"]?.string else { return nil }
        func s(_ k: String) -> String { j[k]?.string ?? "" }
        switch event {
        case "heading": return .heading(s("text"))
        case "say": return .say(s("text"))
        case "hint": return .hint(s("text"))
        case "notice": return .notice(s("text"))
        case "log": return .log(s("text"))
        case "steps": return .steps(s("title"), (j["steps"]?.array ?? []).compactMap(\.string))
        case "qr": return .qr(purpose: s("purpose"), data: s("data"), fallback: s("fallback"))
        case "waiting": return .waiting(s("text"), skippable: j["skippable"]?.bool ?? false)
        case "waited": return .waited(j["ok"]?.bool ?? false)
        case "status": return (try? JSONDecoder().decode(LabStatus.self, from: Data(line.utf8))).map { .status($0) }
        case "done": return .done(SetupResult(ok: j["ok"]?.bool ?? false, reason: j["reason"]?.string,
                                              message: j["message"]?.string, result: j["result"]?.string))
        case "ask":
            guard let id = j["id"]?.int, let kind = SetupQuestion.Kind(rawValue: s("kind")) else { return nil }
            var q = SetupQuestion(id: id, kind: kind)
            q.text = s("text"); q.initial = s("default"); q.user = s("user"); q.command = s("command")
            q.yes = j["yes"]?.string ?? "Yes"; q.no = j["no"]?.string ?? "No"
            q.retry = j["retry"]?.bool ?? false
            q.options = (j["options"]?.array ?? []).compactMap {
                guard let id = $0["id"]?.string, let label = $0["label"]?.string else { return nil }
                return .init(id: id, label: label)
            }
            return .ask(q)
        default: return nil
        }
    }
}

public enum SetupAction: Equatable, Sendable {
    case claude, accessPoint, addAndroid, addIPhone, update
    case certificate(String), test(String), power(String), remove(String)

    public var arguments: [String] {
        switch self {
        case .claude: return ["claude"]
        case .accessPoint: return ["access-point"]
        case .addAndroid: return ["add-android"]
        case .addIPhone: return ["add-iphone"]
        case .update: return ["update"]
        case .certificate(let n): return ["certificate", n]
        case .test(let n): return ["test", n]
        case .power(let n): return ["power", n]
        case .remove(let n): return ["remove", n]
        }
    }
    public var title: String {
        switch self {
        case .claude: return "Claude and Remote Control"
        case .accessPoint: return "Wi-Fi access point"
        case .addAndroid: return "Add an Android phone"
        case .addIPhone: return "Add an iPhone"
        case .update: return "Update the box"
        case .certificate(let n): return "Certificate on \(n)"
        case .test(let n): return "Test \(n)"
        case .power(let n): return "Power control for \(n)"
        case .remove(let n): return "Remove \(n)"
        }
    }
}

/// One connection to lab-setup.
public final class SetupSession: Sendable {
    public let events: AsyncStream<SetupEvent>
    private let channel: LineChannel

    public init(_ transport: Transport, arguments: String) throws {
        let ch = try transport.open("lab-setup \(arguments) --json", as: .admin)
        channel = ch
        events = AsyncStream { cont in
            let task = Task {
                var ended = false
                for await line in ch.lines {
                    guard let e = SetupEvent.parse(line) else { continue }
                    cont.yield(e)
                    switch e { case .done, .status: ended = true; default: break }
                }
                if !ended {
                    let why = ch.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.yield(.done(SetupResult(ok: false, reason: "error",
                                                 message: why.isEmpty ? "The connection to the box closed." : why)))
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel(); ch.close() }
        }
    }
    public static func start(_ transport: Transport, _ action: SetupAction) throws -> SetupSession {
        try SetupSession(transport, arguments: "--do " + action.arguments.map(shellQuote).joined(separator: " "))
    }
    public func answer(_ id: Int, _ value: JSONValue) { channel.send(JSONValue.object(["id": .number(Double(id)), "answer": value]).line) }
    public func cancel() { channel.send(#"{"cancel":true}"#) }
    public func close() { channel.close() }
}
