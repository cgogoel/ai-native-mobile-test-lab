import Foundation

/// A pretend box with two phones, for trying the app (and testing it) without hardware.
public final class DemoTransport: Transport, @unchecked Sendable {
    final class World { var phones: [(String, String, String)] = [("pixel", "android", "10.77.0.12"), ("iphone", "ios", "10.77.0.13")]
        var capturing: [String: String] = [:]; var log: [String] = []; var verified: Set<String> = []; var frames = 0; var passed: Set<String> = []; var protected: [Bool] = []
        var probes: [JSONValue] = []; var facts = JSONValue.null; var awake = false; var software = 1; var loaded = false; var removed: Set<String> = [] }
    let world = Locked(World())
    /// Every tool call and command, for tests.
    public var log: [String] { world.with { $0.log } }
    let delay: UInt64
    public init(delay: TimeInterval = 0.5) { self.delay = UInt64(delay * 1e9) }

    public func run(_ command: String, as user: BoxUser, input: String?, timeout: TimeInterval) async -> CommandResult {
        world.with { $0.log.append(command) }
        func ok(_ s: String) -> CommandResult { CommandResult(status: 0, data: Data(s.utf8)) }
        if command == BoxHealth.command { return ok("host=demo-box\nsoftware=\(world.with { $0.software })\nuptime=93784\nload=0.42\ncores=6\nmem=31\ndisk=12\nsvc:claude-rc=active\nsvc:ios-tunneld=active\nsvc:hostapd@labap0=active\n") }
        if command == BoxVersion.command {
            return ok(world.with { $0.software } > 1 ? #"{"event":"version","state":"current","installed":"2222222222","installed_date":"2026-12-28","latest":"2222222222","latest_date":"2026-12-28","behind":0,"changes":[]}"#
                : #"{"event":"version","state":"behind","installed":"1111111111","installed_date":"2026-12-22","latest":"2222222222","latest_date":"2026-12-28","behind":2,"changes":["Check app facts","Repeat early probes"]}"#)
        }
        if command.contains("screencap") || command.contains("/screenshot") {
            let png = DemoScreen.png(tick: world.with { $0.frames += 1; return $0.frames })
            return command.contains("screencap") ? CommandResult(status: 0, data: png)
                : ok(JSONValue.object(["value": .string(png.base64EncodedString())]).line)
        }
        return ok("")
    }
    public func fetchRun(_ folder: String, to d: URL) async -> CommandResult {
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        for (n, s) in [("traffic.har", #"{"log":{"entries":[]}}"#), ("meta.json", "{}"), ("mitmdump.log", "simulated")] { try? Data(s.utf8).write(to: d.appendingPathComponent(n)) }
        return CommandResult(status: 0)
    }
    public func send(_ file: URL, to command: String, as user: BoxUser) async -> CommandResult {
        world.with { $0.log.append("send:" + file.lastPathComponent) }
        if command.contains("lab/files") { return CommandResult(status: 0, data: Data("0123456789abcdef.\(file.pathExtension)\n".utf8)) }
        return CommandResult(status: 0, data: Data("Success".utf8))
    }
    public func terminalCommand(_ command: String, as user: BoxUser) -> String { "echo 'Simulated box: nothing to do here.'" }

    public func open(_ command: String, as user: BoxUser) throws -> LineChannel {
        world.with { $0.log.append(command) }
        if command == "lab-mcp" { return DemoChannel { [self] line, out in await mcp(line, out) } }
        if command.hasPrefix("lab-setup") {
            let ch = DemoChannel(nil)
            Task { await setup(command, ch) }
            return ch
        }
        if command.contains("claude -p") {
            let ch = DemoChannel(nil), tools = command.contains("--allowedTools")
            let sorting = command.contains("You sort mobile app scanner findings")
            if command.contains("You write attack paths for a mobile app") {
                let n = world.with { $0.log.filter { $0.contains("You write attack paths for a mobile app") }.count }
                Task { try? await Task.sleep(nanoseconds: delay); ch.emit(JSONValue.object(["type": .string("result"), "subtype": .string("success"), "is_error": .bool(false), "result": .string(n == 1 ? "Here it is: {\"paths\":[]}" : Self.paths)]).line); ch.finish() }
                return ch
            }
            Task { if sorting { await sort(ch) } else { await claude(tools, ch) } }
            return ch
        }
        throw LabError("The simulated box doesn't have that.")
    }

    static let facts = JSONValue.parse(#"{"platform":"android","version":"1.0","min_sdk":24,"target_sdk":34,"network":{"cleartext":true,"cleartext_domains":[],"user_certificates":false,"user_certificate_domains":[]},"requested_permissions":["android.permission.CAMERA"],"links":{"web":["shop.example.com"],"asks_to_verify":[],"own_schemes":[],"verified":{}}}"#)!
    static let handoffs = JSONValue.parse(#"{"handoffs":{"downloaded_code":[{"host":"cdn.ads.example.net","from":"cdn.ads.example.net/sdk/update.jar","kind":"Android code","plain_http":false,"named_by":{"from":"update.ads.example.net/check","host":"update.ads.example.net","plain_http":false,"gives_its_hash":true}}],"http_addresses":[{"from":"dns.shop.example.com/get","host":"dns.shop.example.com","addresses":2,"used_for":[{"host":"api.shop.example.com","also_in_dns":false}]}]},"loaded_code":[{"path":"/data/user/0/com.example.shop/app_ads/update.jar","kind":"Android code","downloaded_from":"cdn.ads.example.net/sdk/update.jar","seen_in":"loaded/02-loaded.json"}],"long_connections":[{"kind":"tcp","host":"push.shop.example.com:80","encrypted":false,"readable":true,"sent":4,"received":9}]}"#)!
    static let info = JSONValue.parse(#"{"version":"1.0","target_sdk":34,"debuggable":false,"allow_backup":true,"exposed":[{"kind":"activity","name":"com.x.Share","permission":null},{"kind":"service","name":"com.x.SyncService","permission":"com.x.SYNC"},{"kind":"receiver","name":"com.x.ResetReceiver","permission":null},{"kind":"provider","name":"com.x.Accounts","authority":"com.x.accounts","permission":null}],"not_exposed":["com.x.PrivateActivity"]}"#)!

    static let paths = #"""
    {"title":"Example Shop","app":"com.example.shop","version":"1.0","attackers":[{"id":"net","name":"Someone on the same network"},{"id":"app","name":"Another app (no permissions)"}],
     "weaknesses":[{"id":"w1","name":"Help page over HTTP","area":"Network","kind":"cleartext traffic","place":"com.example.shop.Page.open","what":"The help page is loaded without encryption.","evidence":["http://help.shop.example.com/a"],"severity":"high","gives":"Choice of the page"},
      {"id":"w2","name":"Page | functions","area":"App","kind":"WebView bridge","place":"com.example.shop.Page.open","what":"Any page reaches native functions.","evidence":["WebView.addJavascriptInterface"],"severity":"medium","gives":"Calls into the app"},
      {"id":"w3","name":"Invented loader","area":"App","kind":"dynamic code loading","place":"com.nowhere.Loader.run","what":"Made up.","evidence":["com.nowhere.Loader"],"severity":"high","gives":"Code"}],
     "goals":[{"id":"g1","name":"Calls into the app from a page"}],
     "paths":[{"title":"Changed help page to app functions","goal":"g1","impact":"High","feasibility":"Same network","needs":"Help opened once","result":"A page calls the app","ways":[["net","w1","w2"],["app","w3"]],
       "steps":[{"step":"Changed page to script","verify":"The page is replaced","evidence":"Traffic","holds":"It opens","stopped":"It is refused"}]}]}
    """#

    // MARK: lab-mcp
    private func mcp(_ line: String, _ out: (String) -> Void) async {
        guard let j = JSONValue.parse(line), let id = j["id"] else { return }
        func reply(_ v: JSONValue) { out(JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": v]).line) }
        switch j["method"]?.string {
        case "tools/list": reply(.object(["tools": .array(["ui_tree", "tap_text", "probe_app", "check_phone", "uninstall_app", "ensure_app", "app_facts", "probe_redirect", "loaded_code", "alter_replies", "start_trace", "plant_entries", "app_file_overview", "pass_through"].map { .object(["name": .string($0), "description": .string("demo")]) }
            + [.object(["name": .string("start_capture"), "inputSchema": .object(["properties": .object(["record_screen": .object([:]), "protect_servers": .object([:])])])])])]))
        case "tools/call":
            let n = j["params"]?["name"]?.string ?? "", a = j["params"]?["arguments"] ?? .null
            world.with { $0.log.append("tool:" + n) }
            let (v, err) = tool(n, a)
            var r: [String: JSONValue] = ["content": .array([.object(["type": .string("text"), "text": .string(v.string ?? v.line)])]), "isError": .bool(err)]
            if v.string == nil { r["structuredContent"] = v.array != nil ? .object(["result": v]) : v }
            reply(.object(r))
        default: reply(.object([:]))
        }
    }
    private func tool(_ n: String, _ a: JSONValue) -> (JSONValue, Bool) {
        let p = a["phone_name"]?.string ?? ""
        return world.with { w in
            switch n {
            case "list_apps": return (.array([.string("com.example.shop"), .string("com.example.bank")]), false)
            case "list_phones":
                return (.array(w.phones.map { x in .object(["name": .string(x.0), "type": .string(x.1), "serial": .string("DEMO-" + x.0), "capture_mode": .string("ap"),
                    "ap_ip": .string(x.2), "state": .string(x.1 == "ios" ? "connected" : "device"), "capturing": w.capturing[x.0].map { .string($0) } ?? .null]) }), false)
            case "uninstall_app": w.removed.insert(a["app_id"]?.string ?? ""); return (.object(["removed": .bool(true), "copy_kept": .bool(p != "iphone")]), false)
            case "ensure_app": return (.string(w.removed.remove(a["app_id"]?.string ?? "") != nil ? "put back from the box's copy" : "installed"), false)
            case "check_phone":
                let was = w.awake
                if a["fix"]?.bool == true, p != "iphone" { w.awake = true }
                func c(_ id: String, _ t: String, _ ok: Bool?, _ v: String, _ fix: Bool, _ how: String = "") -> JSONValue {
                    .object(["id": .string(id), "title": .string(t), "ok": ok.map { .bool($0) } ?? .null, "value": .string(v), "fixable": .bool(fix), "how": .string(how)])
                }
                let list = p == "iphone" ? [c("passcode", "No passcode", true, "not asking for one", false), c("auto_lock", "Auto-Lock set to Never", nil, "iOS doesn't say", false, "Settings > Display & Brightness > Auto-Lock > Never.")]
                    : [c("stay_awake", "Screen stays on while charging", w.awake, w.awake ? "on" : "off", !w.awake), c("screen_lock", "No screen lock", true, "none", false)]
                return (.object(["phone": .string(p), "parked": .bool(false), "checks": .array(list), "fixed": .array(w.awake && !was ? [.string("Screen stays on while charging")] : [])]), false)
            case "app_facts":
                // As the box does: whatever was asked is there, and the texts aren't
                let answers = Dictionary((a["look"]?.array ?? []).compactMap { q in q["id"]?.string.map { ($0, JSONValue.object(["found": .bool(true), "count": .number(1), "file": .string("classes.dex")])) } }, uniquingKeysWith: { a, _ in a })
                w.facts = .object(["facts": Self.facts, "answers": .object(answers)])
                return (w.facts, false)
            case "probe_redirect":
                let r = JSONValue.object(["request": .object(["op": .string("redirect"), "component": a["component"] ?? .null]), "status": .string("redirected"), "file": .string("probe/0\(w.probes.count + 2)-redirect.json")])
                w.probes.append(r); return (r, false)
            case "probe_info": return (Self.info, false)
            case "probe_app":
                var q = a.object ?? [:]; q["phone_name"] = nil; q["app_id"] = nil
                let op = a["op"]?.string ?? "", n = w.probes.count + 2
                var r: [String: JSONValue] = ["request": .object(q), "status": .string("reached"), "file": .string("probe/0\(n)-\(op).json")]
                if op == "activity" || op == "deeplink" { r["screenshot"] = .string("probe/0\(n)-\(op).png") }
                if op == "service" { r["status"] = .string("denied") }
                if op == "query" { r["columns"] = .array([.string("_id"), .string("email")]); r["row_count"] = .number(2) }
                w.probes.append(.object(r)); return (.object(r), false)
            case "pass_through":
                func hosts(_ k: String) -> [String] { (a[k]?.array ?? []).compactMap(\.string) }
                w.passed = w.passed.union(hosts("hosts")).subtracting(hosts("decrypt").contains("*") ? w.passed : Set(hosts("decrypt")))
                return (.object(["automatic": a["automatic"] ?? .bool(true), "asked_for": .array(w.passed.sorted().map { .string($0) }), "kept_decrypted": .array(hosts("decrypt").filter { $0 != "*" }.map { .string($0) }),
                    "connections": .array([.object(["host": .string("pinned.example.com"), "refused": .number(1), "how": .string("refused the certificate"), "let_through": .number(2), "decrypted": .number(0), "background": .bool(false)])])]), false)
            case "loaded_code": w.loaded = true; return (.object(["files": Self.handoffs["loaded_code"]!]), false)
            case "start_trace": return (.string("watching"), false)
            case "start_capture":
                w.probes = []; w.loaded = false; w.protected.append(a["protect_servers"]?.bool ?? true)
                if w.capturing[p] != nil { return (.string("\(p) is already capturing"), true) }
                let f = "20261222-120000-\(p)-\(a["label"]?.string ?? "x")"; w.capturing[p] = f
                return (.string("capturing into /home/claude/lab/captures/\(f)."), false)
            case "stop_capture": return (.object(["run": w.capturing.removeValue(forKey: p).map { .string($0) } ?? .null, "log": .string("stopped")]), false)
            case "app_file_overview":
                return (JSONValue.parse(#"{"package":"com.example.shop","facts":{"version":"1.0"},"exposed":[{"kind":"activity","name":"com.example.shop.Links","links":["shop://"]}],"code":{"web views":{"places":1,"first":{"com.example.shop.Page.open":["WebView.addJavascriptInterface"]}}},"addresses":["http://help.shop.example.com/a"]}"#)!, false)
            case "analyse_run":
                var j = JSONValue.parse(#"{"requests":18,"hosts_total":4,"hosts":[{"host":"api.example.com","requests":9},{"host":"cdn.example.net","requests":5}],"background_hosts":[{"host":"play.googleapis.com","requests":3}],"plain_http":{"count":1,"examples":["ads.example.org/pixel"]},"tls_failures":{"client":[["pinned.example.com",2]],"server":[]},"notes":["Simulated."]}"#)!.object!
                j.merge(Self.handoffs.object!) { _, b in b }
                j["hosts"] = .array(j["hosts"]!.array! + ["update.ads.example.net", "cdn.ads.example.net"].map { .object(["host": .string($0), "requests": .number(1)]) })
                if !w.loaded { j["loaded_code"] = nil }
                j["app_info"] = Self.info; j["probes"] = .array(w.probes); j["app_facts"] = w.facts
                return (.object(j), false)
            default: return (.string("ok"), false)
            }
        }
    }

    // MARK: Claude
    private func sort(_ ch: DemoChannel) async {
        var ids: [String] = []
        for await l in ch.sent { if let id = JSONValue.parse(l)?["id"]?.string { ids.append(id) } }
        for w in ["Looking ", "at each ", "issue type. "] {
            try? await Task.sleep(nanoseconds: delay)
            ch.emit(JSONValue.object(["type": .string("stream_event"), "event": .object(["delta": .object(["text": .string(w)])])]).line)
        }
        let list = JSONValue.array(ids.map { .object(["id": .string($0), "check": .string("cleartext"), "why": .string("Simulated answer.")]) }).line
        ch.emit(JSONValue.object(["type": .string("result"), "subtype": .string("success"), "is_error": .bool(false), "result": .string(list)]).line)
        ch.finish()
    }
    private func claude(_ tools: Bool, _ ch: DemoChannel) async {
        func say(_ s: String) async { try? await Task.sleep(nanoseconds: delay); ch.emit(s) }
        if tools {
            await say(#"{"type":"assistant","message":{"content":[{"type":"text","text":"I'll look at the screen first."},{"type":"tool_use","id":"t1","name":"mcp__lab__ui_tree","input":{"phone_name":"pixel"}}]}}"#)
            await say(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":[{"type":"text","text":"0: button \"Continue\""}]}]}}"#)
            await say(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"mcp__lab__tap_text","input":{"phone_name":"pixel","text":"Continue"}}]}}"#)
            await say(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","content":"tapped 'Continue'"}]}}"#)
        }
        await say(#"{"type":"result","subtype":"success","is_error":false,"result":"\#(tools ? "Opened the app and visited its main screens." : "## Simulated summary\\n\\nThe app contacted its own API and one ad host over plain HTTP.")"}"#)
        ch.finish()
    }

    // MARK: lab-setup
    private func setup(_ command: String, _ ch: DemoChannel) async {
        func pause() async { try? await Task.sleep(nanoseconds: delay) }
        func ev(_ s: String) { ch.emit(s) }
        func done(_ ok: Bool) { ev(#"{"event":"done","ok":\#(ok)\#(ok ? "" : #","reason":"cancelled""#)}"#); ch.finish() }
        if command.contains("--status") {
            let ph = world.with { w in w.phones.map { #"{"name":"\#($0.0)","type":"\#($0.1)","serial":"DEMO-\#($0.0)","mode":"ap","ip":"\#($0.2)","port":null,"extra":"-","state":"connected","decryption_verified":\#(w.verified.contains($0.0) ? "\"2026-12-22\"" : "null")}"# } }
            ev(#"{"event":"status","protocol":1,"lab_user":"claude","claude_signed_in":true,"remote_control":true,"access_point":{"configured":true,"running":true,"ssid":"lab-test","adapter_available":true},"phones":[\#(ph.joined(separator: ","))],"tailscale_ip":null}"#)
            ch.finish(); return
        }
        if command.contains("--do update") {
            ev(#"{"event":"heading","text":"Update the lab software"}"#)
            ev(#"{"event":"steps","title":"What's new:","steps":["Check app facts","Repeat early probes"]}"#)
            ev(#"{"event":"ask","id":1,"kind":"confirm","text":"Update now? It usually takes a few minutes, and can't be stopped partway.","yes":"Update","no":"Cancel"}"#)
            guard await ch.answer(1)?.bool == true else { return done(false) }
            for s in ["Installing packages", "Lab scripts", "Lab MCP server"] { ev(#"{"event":"log","text":"== \#(s)"}"#); await pause() }
            world.with { $0.software += 1 }
            ev(#"{"event":"notice","text":"Updated to 2222222 (2026-12-28)."}"#); return done(true)
        }
        if command.contains("add-android") {
            ev(#"{"event":"heading","text":"Add an Android phone"}"#)
            ev(#"{"event":"steps","title":"On the phone:","steps":["Settings > About phone: tap Build number 7 times.","Developer options: turn on USB debugging and Stay awake.","Plug it into the box, and allow USB debugging."]}"#)
            ev(#"{"event":"waiting","text":"a new Android phone with USB debugging allowed","skippable":false}"#); await pause()
            ev(#"{"event":"hint","text":"Found it. Unlock the phone and approve the USB debugging prompt."}"#); await pause()
            if ch.takeCancel() { return done(false) }
            ev(#"{"event":"waited","ok":true}"#)
            ev(#"{"event":"ask","id":1,"kind":"text","text":"Short name for this phone:","default":"razr"}"#)
            guard let n = await ch.answer(1)?.string else { return done(false) }
            ev(#"{"event":"ask","id":2,"kind":"confirm","text":"Join \#(n) to the lab Wi-Fi (lab-test)?","yes":"Join","no":"Cancel"}"#)
            guard await ch.answer(2)?.bool == true else { return done(false) }
            world.with { $0.phones.append((n, "android", "10.77.0.14")) }
            ev(#"{"event":"notice","text":"\#(n) is added."}"#); return done(true)
        }
        if command.contains("--do test ") || command.contains("--do certificate ") {
            let n = command.split(separator: " ").dropLast().last.map(String.init) ?? ""
            ev(#"{"event":"heading","text":"Test \#(n)"}"#)
            ev(#"{"event":"qr","purpose":"url","data":"https://example.com/?demo","fallback":""}"#)
            ev(#"{"event":"ask","id":1,"kind":"continue","text":"Continue once the page shows (or shows an error)"}"#)
            guard await ch.answer(1) != nil else { return done(false) }
            world.with { _ = $0.verified.insert(n) }
            ev(#"{"event":"notice","text":"\#(n) works: the box captured the page and decrypted its HTTPS."}"#)
            ev(#"{"event":"done","ok":true,"result":"ok"}"#); ch.finish(); return
        }
        ev(#"{"event":"notice","text":"The simulated box doesn't do this step."}"#); done(true)
    }
}

final class DemoChannel: LineChannel, @unchecked Sendable {
    let lines: AsyncStream<String>
    private let out: AsyncStream<String>.Continuation
    private let input: AsyncStream<String>
    private let feed: AsyncStream<String>.Continuation
    private let cancelled = Locked(false)
    var errorText: String { "" }

    init(_ handler: ((String, (String) -> Void) async -> Void)?) {
        (lines, out) = AsyncStream.makeStream()
        (input, feed) = AsyncStream.makeStream()
        if let handler {
            let input = self.input, out = self.out
            Task { for await l in input { await handler(l) { out.yield($0) } }; out.finish() }
        }
    }
    func send(_ line: String) { if line.contains("\"cancel\"") { cancelled.with { $0 = true } }; for l in line.split(separator: "\n") { feed.yield(String(l)) } }
    func close() { feed.finish() }
    func terminate() { feed.finish(); out.finish() }
    var sent: AsyncStream<String> { input }
    func emit(_ s: String) { out.yield(s) }
    func finish() { out.finish() }
    func takeCancel() -> Bool { cancelled.with { let c = $0; $0 = false; return c } }
    func answer(_ id: Int) async -> JSONValue? {
        for await l in input {
            guard let j = JSONValue.parse(l) else { continue }
            if j["cancel"]?.bool == true { return nil }
            if j["id"]?.int == id { return j["answer"] }
        }
        return nil
    }
}
