import Foundation

/// What a model is asked to do. Each can have its own Claude model.
public enum ModelUse: String, Codable, CaseIterable, Identifiable, Sendable {
    case capture, validation, sorting, paths, summaries
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .capture: return "Traffic captures"
        case .validation: return "Finding validation"
        case .sorting: return "Sorting findings"
        case .paths: return "Writing attack paths"
        case .summaries: return "Test summaries"
        }
    }
}

/// The Claude models a person can choose. The short names always mean the newest of their kind that the box's Claude Code knows.
public enum ClaudeModel {
    /// Leaves the choice to Claude Code and the account.
    public static let standard = ""
    /// For summaries: whichever drove the test.
    public static let same = "same"
    public static let mythos = "claude-mythos-5-2"
    public static let known = [standard, "opus", "sonnet", "haiku", "fable", mythos]

    public static func title(_ m: String) -> String {
        switch m {
        case standard: return "Account default"
        case same: return "Same as the test"
        case "opus", "sonnet", "haiku", "fable": return m.capitalized
        case mythos: return "Mythos 5.2"
        default: return m
        }
    }
    public static func note(_ m: String) -> String? {
        if m == mythos { return "Mythos is only for organizations Anthropic has verified. If the account on the box isn't in one, the work stops with an error. Fable is the same model, open to everyone, with more safeguards." }
        if m.contains("fable") { return "Fable can use paid usage credits, and isn't asked about first when it runs from here." }
        return nil
    }
    /// A name to pass on: an alias like opus[1m], or a full name.
    public static func isName(_ s: String) -> Bool { s.count <= 80 && s.range(of: #"^[a-z][a-z0-9.-]*(\[1m\])?$"#, options: .regularExpression) != nil }
    /// Whether the model that answered is the one that was asked for.
    static func fits(_ asked: String, _ answered: String) -> Bool {
        let a = asked.replacingOccurrences(of: "[1m]", with: "")
        if asked == standard || asked == same || ["default", "best", "opusplan"].contains(a) { return true }
        return a.hasPrefix("claude-") ? answered.hasPrefix(a) : answered.contains(a)
    }
}

extension Driver {
    /// "Claude (Sonnet)", so results say which one it was.
    public var title: String { kind == .claude && !model.isEmpty ? "\(name) (\(ClaudeModel.title(model)))" : name }
}

extension AppModel {
    public func claudeModel(_ u: ModelUse) -> String { claudeModels[u.rawValue] ?? (u == .summaries ? ClaudeModel.same : ClaudeModel.standard) }
    /// The model to use for something. Only Claude has several to choose from here.
    func chosen(_ d: Driver, for u: ModelUse) -> Driver {
        guard d.kind == .claude, d.model.isEmpty else { return d }
        var d = d; d.model = claudeModel(u); return d
    }
    public var claudeChoices: [String] { ClaudeModel.known + otherClaude }
    /// Adds a model by its name, for one this app doesn't list or to stay on one version.
    public func addClaude(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard ClaudeModel.isName(n) else { message = "That doesn't look like a model name. Use one like claude-opus-5-5."; return }
        if !claudeChoices.contains(n) { otherClaude.append(n) }
    }
    public func removeClaude(_ name: String) {
        otherClaude.removeAll { $0 == name }
        claudeModels = claudeModels.filter { $0.value != name }
    }
    /// Asks one short question, to see whether the account on the box may use a model.
    public func tryClaude(_ m: String) async -> String {
        guard let transport, link == .connected, let t = try? await LabTools(transport) else { return "Connect to the box first." }
        var d = Driver.claude; d.model = m
        var answered = "", problem: String?
        for await e in AgentRunner(driver: d, transport: transport, tools: t).run(system: "Answer in one word.", prompt: "Reply with OK.", useTools: false) {
            if case .model(let s) = e { answered = s }
            if case .failed(let s) = e { problem = s }
        }
        await t.close()
        if let problem { return "Didn't work: \(problem.prefix(240))" }
        return answered.isEmpty ? "Works" : ClaudeModel.fits(m, answered) ? "Works: \(answered)" : "\(answered) answered instead"
    }
}
