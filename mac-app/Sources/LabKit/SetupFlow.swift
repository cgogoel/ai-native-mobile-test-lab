import Foundation
import Observation

/// One setup step as a conversation: what lab-setup has said, and what it's waiting for.
@MainActor @Observable public final class SetupFlow: Identifiable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case heading, text, hint, notice, log, steps([String]), qr(data: String, fallback: String) }
        public let id: Int
        public let kind: Kind
        public var text: String
    }
    public nonisolated let id = UUID()
    public let action: SetupAction?
    public private(set) var entries: [Entry] = []
    public private(set) var question: SetupQuestion?
    /// Text of the current wait, and whether it can be skipped.
    public private(set) var waiting: (text: String, skippable: Bool)?
    public private(set) var result: SetupResult?
    /// The installer is running on the box. It goes on to the end even without this app.
    public private(set) var installing = false
    private let model: AppModel
    private var session: SetupSession?
    private var sentPassword: String?
    private var save = false

    public init(_ model: AppModel, _ action: SetupAction?) { self.model = model; self.action = action }

    public func run() async {
        guard session == nil else { return }
        do {
            let s = try model.setupSession(action)
            session = s
            for await e in s.events { handle(e, s) }
        } catch { result = SetupResult(ok: false, reason: "error", message: error.localizedDescription) }
        question = nil; waiting = nil
        if installing {
            // The open connection still runs the old software. Not cancelled if the window is closed.
            waiting = ("a new connection to the box", false)
            let m = model
            await Task { await m.reconnect() }.value
            waiting = nil
            if let r = result, !r.ok, r.reason == "error" {
                result = SetupResult(ok: false, reason: "error", message: "The connection was lost during the update. The box carries on installing by itself. Give it a few minutes, then see the version on the Status page.")
            } else if model.link == .connected { add(.notice, "Reconnected to the box.") }
            installing = false
        }
        if result?.ok == true, action != nil { await readStatus() }
        await model.refresh()
    }
    private func readStatus() async {
        guard let s = try? model.setupSession(nil) else { return }
        for await e in s.events {
            switch e {
            case .status(let st): model.setupReported(st)
            case .ask(let q):
                if q.kind == .password, !q.retry, let p = model.adminPassword { s.answer(q.id, .string(p)) } else { s.cancel() }
            default: break
            }
        }
    }

    private func add(_ k: Entry.Kind, _ t: String) {
        if k == .log, entries.last?.kind == .log { entries[entries.count - 1].text += "\n" + t; return }
        entries.append(Entry(id: entries.count, kind: k, text: t))
    }
    private func handle(_ e: SetupEvent, _ s: SetupSession) {
        // Anything after a password that isn't "wrong, try again" means it was accepted
        if let p = sentPassword {
            if case .ask(let q) = e, q.kind == .password, q.retry { if model.adminPassword == p { model.forgetPassword() } }
            else if case .done(let r) = e, r.reason == "not_authorized" { model.forgetPassword() }
            else { model.rememberPassword(p, save: save) }
            sentPassword = nil
        }
        switch e {
        case .heading(let t): add(.heading, t)
        case .say(let t): add(.text, t)
        case .hint(let t): add(.hint, t)
        case .notice(let t): add(.notice, t)
        case .log(let t): add(.log, t); if action == .update { installing = true }
        case .steps(let t, let list): add(.steps(list), t)
        case .qr(_, let d, let f): add(.qr(data: d, fallback: f), "")
        case .waiting(let t, let skip): waiting = (t, skip)
        case .waited: waiting = nil
        case .ask(let q):
            if q.kind == .password, !q.retry, let p = model.adminPassword { sentPassword = p; s.answer(q.id, .string(p)) }
            else { question = q }
        case .status(let st): model.setupReported(st); result = SetupResult(ok: true)
        case .done(let r): result = r
        }
    }

    public func answer(_ v: JSONValue, savePassword: Bool = false) {
        guard let q = question else { return }
        if q.kind == .password { sentPassword = v.string; save = savePassword }
        question = nil
        session?.answer(q.id, v)
    }
    /// Goes back at a question; ends only the wait if it's one that can be skipped.
    public func cancel() { question = nil; session?.cancel() }
    /// Closing the window ends the step, and stops any capture it started.
    public func close() { if result == nil { session?.cancel(); session?.close() } }

    public func terminalCommand(_ q: SetupQuestion) -> String {
        model.transport?.terminalCommand(q.command, as: q.user == model.box?.labUser ? .lab : .admin) ?? ""
    }
}

/// Things to run in Terminal before the box can be reached or has its software.
public enum FirstSteps {
    public static let repository = "https://github.com/cgogoel/ai-native-mobile-test-lab.git"
    public static let install = """
    d=$HOME/ai-native-mobile-test-lab; if [ -d "$d/.git" ]; then git -C "$d" pull --ff-only; else git clone \(repository) "$d"; fi && cd "$d" && bash bootstrap.sh
    """
    /// For a box from before lab-setup could update itself.
    public static let update = """
    d=$HOME/ai-native-mobile-test-lab; if [ -d "$d/.git" ]; then git -C "$d" fetch origin main && git -C "$d" checkout -B main origin/main; else git clone \(repository) "$d"; fi && cd "$d" && bash bootstrap.sh --no-menu
    """
    public static func sshKey(_ b: BoxConnection) -> String {
        "[ -f ~/.ssh/id_ed25519 ] || ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519; ssh-copy-id -i ~/.ssh/id_ed25519.pub \(shellQuote(b.adminUser + "@" + b.host))"
    }
}
