import XCTest
@testable import LabKit

final class Secrets: SecretStore, @unchecked Sendable {
    var d: [String: String] = [:]
    func get(_ k: String) -> String? { d[k] }
    func set(_ k: String, _ v: String?) { d[k] = v }
}

final class LabKitTests: XCTestCase {
    func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    func testConnectionRejectsOptionInjection() {
        for h in ["-oProxyCommand=x", "a b", "x;y", "", "$(id)"] { XCTAssertNotNil(BoxConnection(host: h, adminUser: "me").problem, h) }
        XCTAssertNotNil(BoxConnection(host: "box", adminUser: "-l").problem)
        XCTAssertNotNil(BoxConnection(host: "box", adminUser: "claude").problem)
        XCTAssertNil(BoxConnection(host: "192.168.1.5", adminUser: "chris").problem)
        XCTAssertNil(BoxConnection(host: "testbox", adminUser: "chris").problem)
    }
    func testQuotingSurvivesTwoShells() async {
        let nasty = "a'b \"c\" $(id) `x` \\ ; é"
        let once = "printf %s " + shellQuote(nasty)
        let r = await runProcess("/bin/sh", ["-c", "bash -c " + shellQuote(once)])
        XCTAssertEqual(r.text, nasty)
    }
    func testPowerCommands() {
        func p(_ type: String, _ state: String, _ power: String) -> Phone { Phone(mcp: JSONValue.parse(#"{"name":"x","type":"\#(type)","serial":"S","state":"\#(state)","power":"\#(power)"}"#)!)! }
        let off = p("ios", "absent", "hard"), on = p("ios", "connected", "hard"), manual = p("ios", "absent", "manual")
        XCTAssertEqual(PhoneCommand.start.work(off), .tool("start_phone", ["phone_name": .string("x")])); XCTAssertEqual(PhoneCommand.start.title(off), "Turn On")
        XCTAssertEqual(PhoneCommand.start.work(on), .tool("start_wda", ["phone_name": .string("x")])); XCTAssertEqual(PhoneCommand.stop.title(on), "Turn Off")
        XCTAssertFalse(PhoneCommand.start.applies(to: manual)); XCTAssertFalse(PhoneCommand.stop.applies(to: off))
        XCTAssertEqual(PhoneCommand.stop.title(p("android", "device", "soft")), "Park"); XCTAssertEqual(SetupAction.power("x").arguments, ["power", "x"])
    }
    func testRunFolderNames() {
        XCTAssertTrue(isRunFolder("20261222-101500-pixel-my.label"))
        for s in ["../etc", "20261222-101500-x/../y", "20261222-101500-a..b", "x", "20261222-101500-a b"] { XCTAssertFalse(isRunFolder(s), s) }
    }
    func testTimeoutAndStderr() async {
        let r = await runProcess("/bin/sh", ["-c", "sleep 5"], timeout: 0.3); XCTAssertEqual(r.status, 124)
        let e = await runProcess("/bin/sh", ["-c", "echo no >&2; exit 3"]); XCTAssertEqual(e.status, 3); XCTAssertEqual(e.error, "no\n")
    }
    func testChannelSplitsLines() async throws {
        let c = try ProcessChannel("/bin/sh", ["-c", "read x; printf \"one\\ntwo $x\\nlast\""])
        c.send("hi"); var got: [String] = []
        for await l in c.lines { got.append(l) }
        XCTAssertEqual(got, ["one", "two hi", "last"])
    }
    func testHealthCommandRunsHere() async {
        let r = await runProcess("/bin/bash", ["-c", BoxHealth.command])
        let h = BoxHealth(r.text)
        XCTAssertNotNil(h, r.text); XCTAssertGreaterThan(h?.cores ?? 0, 0); XCTAssertGreaterThan(h?.diskUsed ?? 0, 0); XCTAssertEqual(h?.services.count, 3)
        XCTAssertNil(BoxHealth("garbage"))
    }
    /// Against the real lab-setup, when a test box is prepared for it.
    func testRealSetupStatus() async throws {
        guard let path = ProcessInfo.processInfo.environment["REAL_LAB_SETUP"] else { throw XCTSkip("no lab-setup here") }
        let c = try ProcessChannel("/bin/bash", ["-c", path]); var ok = false
        for await l in c.lines {
            switch SetupEvent.parse(l) {
            case .ask(let q)?: XCTAssertEqual(q.kind, .password); c.send(#"{"id":\#(q.id),"answer":"labpass"}"#)
            case .status(let s)?: XCTAssertEqual(s.protocol, 1); XCTAssertEqual(s.lab_user, "claude"); ok = true
            default: XCTFail(l)
            }
        }
        XCTAssertTrue(ok, c.errorText)
    }
    func testSetupSession() async throws {
        let demo = DemoTransport(delay: 0.01), s = try SetupSession.start(demo, .addAndroid)
        var kinds: [String] = [], end: SetupResult?
        for await e in s.events {
            if case .ask(let q) = e { kinds.append(q.kind.rawValue); s.answer(q.id, q.kind == .text ? .string(q.initial) : .bool(true)) }
            if case .done(let r) = e { end = r }
        }
        XCTAssertEqual(kinds, ["text", "confirm"]); XCTAssertEqual(end?.ok, true)
        XCTAssertNil(SetupEvent.parse(#"{"event":"from-the-future"}"#)); XCTAssertNil(SetupEvent.parse("not json"))
    }
    func testClaudeCommandHasNoShellAccess() {
        let c = AgentRunner.claudeCommand(system: "it's $(id)", useTools: true, maxTurns: 5)
        XCTAssertTrue(c.contains("--tools ''")); XCTAssertTrue(c.contains("--strict-mcp-config"))
        XCTAssertTrue(c.contains("mcp__lab__stop_capture")); XCTAssertFalse(c.contains("Bash"))
        XCTAssertFalse(AgentRunner.claudeCommand(system: "x", useTools: false, maxTurns: 5).contains("--allowedTools"))
    }
    func testOpenAIReply() throws {
        let r = try AgentRunner.parseReply(Data(#"{"choices":[{"message":{"content":null,"tool_calls":[{"id":"a","function":{"name":"tap","arguments":"{\"x\":1}"}}]}}]}"#.utf8))
        XCTAssertEqual(r.calls.first?.name, "tap"); XCTAssertEqual(r.calls.first?.arguments, #"{"x":1}"#)
        XCTAssertThrowsError(try AgentRunner.parseReply(Data(#"{"error":{"message":"no model"}}"#.utf8))) { XCTAssertEqual($0.localizedDescription, "no model") }
    }

    let sarif = #"{"runs":[{"tool":{"driver":{"name":"Scan","rules":[{"id":"R1","shortDescription":{"text":"Cleartext traffic"},"properties":{"tags":["CWE-319"],"security-severity":"7.5"}},{"id":"R2","shortDescription":{"text":"Certificate pinning not implemented"},"properties":{"cwe":"CWE-295"}},{"id":"R3","shortDescription":{"text":"Exported activity"},"properties":{"tags":["CWE-926"]}}]}},"results":[{"ruleId":"R1","level":"note","message":{"text":"Loads http://ads.example.org/p"}},{"ruleId":"R2","message":{"text":"No pins for https://api.example.com"}},{"ruleId":"R2","message":{"text":"No pins for https://pinned.example.com/v1"}},{"ruleId":"R3","message":{"text":"com.x.Share"}},{"ruleId":"R1","message":{"text":"http://never.example.com"}},{"ruleId":"R9","kind":"pass","message":{"text":"fine"}}]}]}"#

    func testSarifAndVerdicts() throws {
        let f = try ScanImport.parse(Data(sarif.utf8), fileName: "a.sarif")
        XCTAssertEqual(f.count, 5); XCTAssertEqual(Set(f.map(\.id)).count, 5)
        XCTAssertEqual(f.first?.severity, .high)
        let a = JSONValue.parse(#"{"hosts":[{"host":"api.example.com"}],"plain_http":{"count":1,"examples":["ads.example.org/p"]},"tls_failures":{"client":[["pinned.example.com",2]]}}"#)!
        func v(_ host: String) -> Outcome { Judge.judge(f.first { $0.hosts == [host] }!, analysis: a, android: true) }
        XCTAssertEqual(v("ads.example.org").verdict, .validated)
        XCTAssertEqual(v("never.example.com").verdict, .inconclusive)
        XCTAssertEqual(v("api.example.com").verdict, .validated); XCTAssertEqual(v("api.example.com").finding.check, .notPinned)
        XCTAssertEqual(v("pinned.example.com").verdict, .inconclusive)
        XCTAssertEqual(Judge.judge(f.first { $0.hosts == ["pinned.example.com"] }!, analysis: a, android: false).verdict, .notReproduced)
        let ipc = f.first { $0.check == .exportedComponent }!, new = BoxFeatures(probe: true)
        XCTAssertEqual(Judge.judge(ipc, analysis: a, android: true).verdict, .notTested)
        XCTAssertEqual(Judge.judge(ipc, analysis: a, android: false, box: new).verdict, .notTested)
        XCTAssertEqual(Judge.judge(ipc, analysis: a, android: true, box: new).verdict, .inconclusive)
    }
    @MainActor func testStopsServerChangesByDefault() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d); XCTAssertTrue(m.features.shield)
        var s = RunSpec(); XCTAssertTrue(s.protect); s.phone = "pixel"; s.app = "com.example.shop"; s.driver = .claude; s.prompt = "Look around"
        await m.start(s); XCTAssertEqual(d.world.with { $0.protected }, [true])
        s.protect = false; await m.start(s); XCTAssertEqual(d.world.with { $0.protected }, [true, false])
        let r = try XCTUnwrap(m.runs.first); XCTAssertEqual(m.store.spec(r).protect, false)
    }
    func testWatchedOnAnIPhone() {
        func f(_ t: String, _ w: String? = nil) -> Finding { var x = Finding(id: t, title: t, detail: "", severity: .low, source: "s", locations: ["Shop/PayView.swift:12"], check: .trace); x.watch = w; return x }
        var box = BoxFeatures(trace: true); box.screens = true
        func v(_ x: Finding, _ a: String) -> Outcome { Judge.judge(x, analysis: JSONValue.parse(a)!, android: false, box: box) }
        let ecb = #"{"trace":{"main_watched":true,"events":[{"kind":"cipher","flags":["ecb"],"at":["PayView.go"],"algorithm":"AES/ECB"}]}}"#
        XCTAssertEqual(v(f("ECB"), ecb).verdict, .validated); XCTAssertEqual(v(f("ECB"), "{}").verdict, .notTested); XCTAssertTrue(v(f("ECB"), "{}").reason.contains("signed for development"))
        XCTAssertEqual(v(f("Missing FLAG_SECURE"), ecb).verdict, .notTested); XCTAssertEqual(v(f("k", "keychain:always"), #"{"trace":{"main_watched":true,"events":[{"kind":"keychain","flags":["always"],"at":["PayView.save"]}]}}"#).verdict, .validated)
    }
    func testVersions() {
        func v(_ s: String) -> AppVersion { AppVersion(s)! }
        XCTAssertTrue(v("1.2.10") > v("1.2.9")); XCTAssertEqual(v("v1.0"), v("1.0.0")); XCTAssertFalse(v("1.0.0") > v("1.0"))
        for b in ["", "x", "1..2", "1.2-beta", "-1", "1.2.3.4.5"] { XCTAssertNil(AppVersion(b), b) }
    }
    /// A whole update, with a stand-in for GitHub and for the signature
    @MainActor func testUpdatesItself() async throws {
        let dir = temp(), files = FileManager.default, id = "org.example.TestLab"
        func make(_ version: String, _ id: String, at u: URL) throws {
            try files.createDirectory(at: u.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": version], format: .xml, options: 0).write(to: u.appendingPathComponent("Contents/Info.plist"))
        }
        let app = dir.appendingPathComponent("Apps/Test Lab.app"); try make("1.0.0", id, at: app)
        func zipped(_ version: String, _ id: String) async throws -> Data {
            let d = temp(); try make(version, id, at: d.appendingPathComponent("Test Lab.app"))
            let r = await runProcess("/bin/sh", ["-c", "cd '\(d.path)' && if command -v zip >/dev/null; then zip -qr u.zip 'Test Lab.app'; else python3 -m zipfile -c u.zip 'Test Lab.app'; fi"]); XCTAssertTrue(r.ok, r.error)
            return try Data(contentsOf: d.appendingPathComponent("u.zip"))
        }
        let sum: @Sendable (Data) -> String = { "h\($0.count)" }   // stands in for SHA-256
        func updater(_ zip: Data, tag: String = "v1.1.0", signedAs: String = "1.1.0", claims: String? = nil) -> Updater {
            let api = Data(#"{"tag_name":"\#(tag)","html_url":"https://github.com/x/y/releases/1","body":"What's new","assets":[{"name":"Test-Lab.zip","size":5,"browser_download_url":"https://github.com/z"},{"name":"Test-Lab.zip.json","size":5,"browser_download_url":"https://github.com/p"}]}"#.utf8)
            let h = sum(zip), good = Updater.message(version: signedAs, sha256: h), proof = Data(#"{"version":"\#(claims ?? signedAs)","sha256":"\#(h)","signature":"\#(good.base64EncodedString())"}"#.utf8)
            return Updater(app: app, current: AppVersion("1.0.0")!, bundleID: id, key: Data(count: 32), fetch: { u, _ in u == Updater.latest ? api : u.path == "/z" ? zip : proof }, verify: { s, m, _ in s == m }, hash: sum)
        }
        func fails(_ u: Updater, _ word: String) async {
            do { let r = try await u.check(); _ = try await u.prepare(try XCTUnwrap(r)); XCTFail(word) } catch { XCTAssertTrue(error.localizedDescription.contains(word), "\(error.localizedDescription) / \(word)") }
        }
        let good = try await zipped("1.1.0", id), now = { try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), format: nil) as? [String: String] }
        let old = try await updater(good, tag: "v1.0.0").check(); XCTAssertNil(old)
        await fails(updater(good, signedAs: "0.9.0", claims: "1.1.0"), "isn't signed"); await fails(updater(good, signedAs: "0.9.0"), "isn't signed")   // an old release passed off as a new one
        var bad = updater(good); bad.hash = { _ in "other" }; await fails(bad, "doesn't match"); bad = updater(good); bad.verify = { _, _, _ in false }; await fails(bad, "isn't signed")
        bad = updater(good); bad.inspect = { _ in "seal broken" }; await fails(bad, "seal broken")
        await fails(updater(try await zipped("1.1.0", "org.other.App")), "different app"); await fails(updater(try await zipped("1.0.5", id)), "different app"); await fails(updater(Data("no zip".utf8)), "unpacked")
        XCTAssertEqual(try now()?["CFBundleShortVersionString"], "1.0.0"); XCTAssertEqual(try files.contentsOfDirectory(atPath: app.deletingLastPathComponent().path), ["Test Lab.app"])   // nothing left behind
        let u = updater(good), found = try await u.check(), r = try XCTUnwrap(found); XCTAssertEqual(r.notes, "What's new")
        try u.install(try await u.prepare(r)); XCTAssertEqual(try now()?["CFBundleShortVersionString"], "1.1.0"); XCTAssertEqual(try files.contentsOfDirectory(atPath: app.deletingLastPathComponent().path), ["Test Lab.app"])
        // Asking and not asking
        let s = UserDefaults(suiteName: "t-" + UUID().uuidString)!, m = AppUpdate(updater: updater(good), current: "1.0.0", settings: s, quit: {})
        await m.check(asked: false); XCTAssertEqual(m.release?.version.text, "1.1.0"); XCTAssertFalse(m.showing)
        let again = AppUpdate(updater: updater(good), current: "1.0.0", settings: s, quit: {}); await again.check(asked: false); XCTAssertEqual(again.state, .idle)   // once a day
        await again.check(asked: true); XCTAssertTrue(again.showing); XCTAssertNotNil(again.release)
        // The window has to be closed before the app quits: macOS refuses to quit while it's open
        let open = Locked([Bool]()); var whole: AppUpdate?
        whole = AppUpdate(updater: updater(good), current: "1.0.0", settings: s, quit: { open.with { $0.append(whole!.showing) } })
        await whole!.check(asked: true); XCTAssertTrue(whole!.showing); await whole!.install(); XCTAssertEqual(open.with { $0 }, [false]); XCTAssertEqual(whole!.state, .working("Restarting…"))
        try files.removeItem(at: app)   // or it would be opened once the tests end
        XCTAssertNil(Updater(app: app, info: ["CFBundleShortVersionString": "1.0.0", "CFBundleIdentifier": id, "TLUpdateKey": ""]))
        XCTAssertNil(AppRelease.read(Data(#"{"tag_name":"v2.0.0","html_url":"https://github.com/x","assets":[{"name":"Test-Lab.zip","browser_download_url":"https://evil.example/z"},{"name":"Test-Lab.zip.json","browser_download_url":"https://github.com/p"}]}"#.utf8)))
    }
    func testPermissionProbe() {
        let i = #"{"exposed":[{"kind":"activity","name":"com.x.Norm","permission":"com.x.NORMAL"},{"kind":"service","name":"com.x.Sig","permission":"com.x.SIG"},{"kind":"provider","name":"com.x.Prov","authority":"com.x.a","permission":"com.x.TYPO"},{"kind":"activity","name":"com.x.Own","permission":"android.permission.DUMP"}],"permission_levels":{"com.x.NORMAL":"normal","com.x.SIG":"signature","com.x.TYPO":"unknown","android.permission.DUMP":"normal"}}"#
        let info = JSONValue.parse(i)!, on = Probes.Means(permits: true), box = BoxFeatures(probe: true, facts: true)
        func f(_ n: String, _ t: String = "Exported component") -> Finding { Finding(id: n, title: "\(t) \(n)", detail: "", severity: .low, source: "s", check: .exportedComponent) }
        func call(_ n: String, _ m: Probes.Means) -> ProbeCall? { Probes.plan([f(n)], info: info, means: m).calls.first }
        XCTAssertEqual(call("com.x.Norm", on)?.tool, "probe_permission"); XCTAssertEqual(call("com.x.Norm", .init())?.tool, "probe_app")   // an older box
        XCTAssertEqual(call("com.x.Prov", on)?.arguments(phone: "p", app: "com.x"), ["phone_name": .string("p"), "app_id": .string("com.x"), "uri": .string("content://com.x.a")])
        for n in ["com.x.Sig", "com.x.Own"] { XCTAssertEqual(call(n, on)?.tool, "probe_app", n) }
        var g = f("com.x.Norm", "Weak permission on"); g.check = .appFact; g.fact = .guardPermission
        XCTAssertEqual(Probes.plan([g], info: info, means: on).calls.count, 1); XCTAssertTrue(Probes.plan([g], info: info).calls.isEmpty)
        func v(_ x: Finding, _ status: String, _ level: String) -> Outcome {
            Judge.judge(x, analysis: JSONValue.parse(#"{"app_info":\#(i),"probes":[{"request":{"op":"activity","component":"com.x.Norm"},"status":"denied","file":"probe/02.json"}],"permission_tries":[{"permission":{"name":"com.x.NORMAL","level":"\#(level)"},"request":{"op":"activity","component":"com.x.Norm"},"status":"\#(status)","file":"probe/03.json"}]}"#)!, android: true, box: box)
        }
        XCTAssertEqual(v(f("com.x.Norm"), "reached", "normal").verdict, .validated); XCTAssertEqual(v(f("com.x.Norm"), "reached", "normal").evidence, ["probe/03.json"]); XCTAssertEqual(v(f("com.x.Norm"), "reached", "unknown").verdict, .validated)
        XCTAssertEqual(v(f("com.x.Norm"), "reached", "dangerous").verdict, .partial); XCTAssertEqual(v(f("com.x.Norm"), "denied", "normal").verdict, .notReproduced); XCTAssertEqual(v(f("com.x.Norm", "SQL injection in"), "reached", "normal").verdict, .partial)
        XCTAssertEqual(v(f("com.x.Norm"), "not_possible", "signature").verdict, .partial)   // nothing was tried, so it goes by the level as before
        XCTAssertEqual(v(g, "reached", "normal").verdict, .validated); XCTAssertTrue(v(g, "reached", "normal").reason.contains("refused")); XCTAssertEqual(v(g, "denied", "normal").verdict, .notReproduced)
    }
    /// The files a person gets: whole, readable, and good for importing again
    @MainActor func testExportsAttackPaths() async throws {
        let dir = temp(); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func run(_ m: AttackMap, _ v: (Int) -> Verdict) -> RunRecord {
            var r = RunRecord(kind: .validation, label: "Path <test> & more", app: m.app, phone: "pixel", driver: "You", prompt: "")
            r.outcomes = m.pieces.enumerated().map { Outcome(finding: $1.finding, verdict: v($0), reason: "Seen <b>here</b> & \"there\" | `x` *y*", evidence: ["traffic.har", "probe/02|a.json"]) }; return r
        }
        var bad = AttackMap.example   // text that would break each format if it weren't escaped
        bad.title = "Sh<op> & \"Co\" | `x`"; bad.version = "1.0"
        for i in bad.nodes.indices { bad.nodes[i].title += [" <script>alert(1)</script>", " a|b \"q\"", " \u{1}]) end;", " 商店の支払い画面を開く長い名前の弱点です"][i % 4] }
        for i in bad.pieces.indices { bad.pieces[i].condition += " </script><!-- ]]> \u{0} *x* [a](b) | c\nnext line"; bad.pieces[i].title += " | <i>" }
        for i in bad.chains.indices { bad.chains[i].title += " <x> | y" }
        for (name, m, r) in [("example", AttackMap.example, run(.example) { $0 % 3 == 0 ? .partial : .validated }), ("valid", AttackMap.example, run(.example) { _ in .validated }), ("bad", bad, run(bad) { Verdict.allCases[$0 % 5] })] {
            let s = PathState(m, runs: [r]), x = PathExport(s, runs: [r]); XCTAssertEqual(x.files.map { ($0.name as NSString).pathExtension }, ["json", "html", "md", "svg"])
            if let out = ProcessInfo.processInfo.environment["EXPORT_DIR"] { for f in x.files { try f.data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + "." + (f.name as NSString).pathExtension)) } }
            XCTAssertFalse(x.html.contains("<script>alert")); XCTAssertEqual(x.html.components(separatedBy: "</script>").count, 2); XCTAssertTrue(x.html.contains("Validated")); XCTAssertTrue(x.html.contains("<svg "))
            var same = m; same.files = []; let back = try XCTUnwrap(PathExport.embedded(x.files[1].data)); XCTAssertEqual(back.nodes, same.nodes); XCTAssertEqual(back.pieces, same.pieces); XCTAssertEqual(back.chains, same.chains); XCTAssertEqual(back.id, m.id)
            // The JSON brings back the paths and every result, on a Mac that has none of the tests
            let j = try XCTUnwrap(PathExport.embedded(x.files[0].data)), there = PathState(j, runs: [])
            XCTAssertEqual(j.pieces, same.pieces); XCTAssertEqual(j.chains, same.chains); XCTAssertEqual(j.edges, same.edges)
            for p in m.pieces { XCTAssertEqual(there.verdict(p), s.verdict(p)); XCTAssertEqual(there.results[p.id]?.reason, s.results[p.id]?.reason); XCTAssertEqual(there.results[p.id]?.evidence, s.results[p.id]?.evidence) }
            XCTAssertEqual(there.routes.map(\.standing), s.routes.map(\.standing)); XCTAssertEqual(there.results.values.first?.from, "Test: Path <test> & more")
            // Without this app's own part it's still the documented layout
            var plain = try XCTUnwrap(JSONSerialization.jsonObject(with: x.files[0].data) as? [String: Any]); plain["test_lab"] = nil
            let other = try AttackMap.read(JSONSerialization.data(withJSONObject: plain), fileName: "x.json"); XCTAssertEqual(other.nodes.count, m.nodes.count); XCTAssertEqual(other.edges.count, m.edges.count); XCTAssertEqual(other.chains.map(\.id), m.chains.map(\.id)); XCTAssertEqual(other.pieces.count, m.pieces.count)
            // Read as an ordinary report, the Markdown gives the same graph and paths
            let md = try AttackMap.read(x.files[2].data, fileName: "x.md"); XCTAssertEqual(md.nodes.count, m.nodes.count); XCTAssertEqual(md.edges.count, m.edges.count); XCTAssertEqual(Set(md.chains.map(\.id)), Set(m.chains.map(\.id))); XCTAssertEqual(md.pieces.count, m.pieces.count)
            XCTAssertEqual(md.app, m.app); XCTAssertEqual(PathExport.origin(x.files[2].data), m.id)
        }
        XCTAssertEqual(PathExport.wrap("com.example.a.very.long.class.name.that.goes.on.and.on.Forever", 160, lines: 2).count, 2); XCTAssertEqual(PathExport.wrap("", 100, lines: 2), []); XCTAssertEqual(PathExport.wrap("Short", 100, lines: 2), ["Short"])
        let a = await connected(DemoTransport(delay: 0.01)), b = await connected(DemoTransport(delay: 0.01)); a.save(.example)
        let one = try XCTUnwrap(a.export(.example, to: dir)), two = try XCTUnwrap(a.export(.example, to: dir)); XCTAssertNotEqual(one, two); XCTAssertNil(a.message)
        let files = try FileManager.default.contentsOfDirectory(at: one, includingPropertiesForKeys: nil); XCTAssertEqual(files.count, 4)
        // Both files of an export are one map, on another Mac and on this one
        let id = await b.importPaths(files.filter { $0.pathExtension != "svg" }); XCTAssertEqual(id, AttackMap.example.id); XCTAssertEqual(b.maps.count, 1); XCTAssertNil(b.message); XCTAssertEqual(b.maps[0].pieces, AttackMap.example.pieces)
        await a.importPaths(files.filter { $0.pathExtension == "md" }); XCTAssertEqual(a.maps.count, 1)
        // Importing onto a Mac that has the paths adds the results. What's decided there counts before them
        var decided = AttackMap.example; decided.manual["I1"] = .init(verdict: .validated, note: "seen in code"); let made = try XCTUnwrap(a.export(decided, to: dir)), json = made.appendingPathComponent(made.lastPathComponent.replacingOccurrences(of: #"-\d+$"#, with: "", options: .regularExpression) + ".json")
        let I1 = try XCTUnwrap(decided.pieces.first { $0.id == "I1" }); XCTAssertEqual(PathState(b.maps[0], runs: []).verdict(I1), .notTested)
        await b.importPaths([json]); XCTAssertEqual(b.maps.count, 1); XCTAssertNil(b.message); XCTAssertEqual(PathState(b.maps[0], runs: []).verdict(I1), .validated); XCTAssertEqual(PathState(b.maps[0], runs: []).results["I1"]?.reason, "Decided by a person: seen in code")
        var own = b.maps[0]; own.manual["I1"] = .init(verdict: .notReproduced, note: "no"); XCTAssertEqual(PathState(own, runs: []).verdict(I1), .notReproduced)
    }
    func testReceivers() {
        let info = JSONValue.parse(#"{"exposed":[{"kind":"receiver","name":"com.x.ShowReceiver"},{"kind":"receiver","name":"com.x.WipeReceiver"}]}"#)!, box = BoxFeatures(probe: true)
        func f(_ n: String) -> Finding { Finding(id: n, title: "Exported receiver \(n)", detail: "", severity: .low, source: "s", check: .exportedComponent) }
        XCTAssertTrue(Probes.aboutReceiver(f("com.x.ShowReceiver"))); XCTAssertTrue(Probes.plan([f("com.x.ShowReceiver")], info: info).calls.isEmpty)
        let c = Probes.plan([f("com.x.ShowReceiver"), f("com.x.WipeReceiver")], info: info, means: .init(receivers: true)).calls
        XCTAssertEqual(c.map(\.op), ["broadcast", "broadcast"]); XCTAssertEqual(c[0].arguments(phone: "p", app: "com.x")["careful"], .bool(true))
        let a = JSONValue.parse(#"{"app_info":{"exposed":[{"kind":"receiver","name":"com.x.ShowReceiver"},{"kind":"receiver","name":"com.x.WipeReceiver"}]},"probes":[{"request":{"op":"broadcast","component":"com.x.ShowReceiver"},"status":"reached","file":"probe/02.json"},{"request":{"op":"broadcast","component":"com.x.WipeReceiver"},"status":"not_sent","why":["its code changes its database"],"file":"probe/03.json"}]}"#)!
        XCTAssertEqual(Judge.judge(f("com.x.ShowReceiver"), analysis: a, android: true, box: box).verdict, .validated)
        let w = Judge.judge(f("com.x.WipeReceiver"), analysis: a, android: true, box: box); XCTAssertEqual(w.verdict, .inconclusive); XCTAssertTrue(w.reason.contains("changes its database"))
        XCTAssertTrue(Probes.again([f("com.x.WipeReceiver")], info: info, tries: [(ProbeCall(op: "broadcast", component: "com.x.WipeReceiver"), a["probes"]!.array![1])], means: .init(receivers: true)).isEmpty)
    }
    func testWhoseTraffic() {
        var f = Finding(id: "a", title: "x", detail: "", severity: .high, source: "x"); f.hosts = ["h.com"]
        func v(_ c: Check, _ row: String, _ more: String = #""hosts":[{"host":"h.com"}],"plain_http":{"count":0,"hosts":{}}"#) -> Outcome {
            f.check = c; return Judge.judge(f, analysis: JSONValue.parse(#"{\#(more),"app_traffic":{"h.com":{\#(row)}}}"#)!, android: true, box: BoxFeatures(trace: true, guarded: true))
        }
        let plain = #""hosts":[{"host":"h.com"}],"plain_http":{"count":1,"hosts":{"h.com":1},"urls":["h.com/x"]}"#
        let app = #""app":2,"app_plain_http":1,"unknown":0,"others":{"com.other":1},"others_plain_http":{}"#, other = #""app":0,"app_plain_http":0,"unknown":0,"others":{"com.other":1},"others_plain_http":{"com.other":1}"#
        XCTAssertEqual(v(.notPinned, app).verdict, .validated); XCTAssertTrue(v(.notPinned, app).reason.contains("app itself"))
        XCTAssertEqual(v(.notPinned, other).verdict, .inconclusive); XCTAssertTrue(v(.notPinned, other).reason.contains("com.other"))
        XCTAssertEqual(v(.notPinned, other.replacingOccurrences(of: #""unknown":0"#, with: #""unknown":1"#)).verdict, .validated)   // one was missed, so it could be the app's
        XCTAssertEqual(v(.cleartext, app, plain).verdict, .validated); XCTAssertEqual(v(.cleartext, other, plain).verdict, .inconclusive)
        // The app used the host, but only over HTTPS: the plain request was another app's
        XCTAssertEqual(v(.cleartext, #""app":2,"app_plain_http":0,"unknown":0,"others":{"com.other":1},"others_plain_http":{"com.other":1}"#, plain).verdict, .inconclusive)
        f.detail = "10.1.2.3"; let ip = #""server_addresses":{"10.1.2.3":["h.com"]}"#
        XCTAssertEqual(v(.contacted, app, ip).verdict, .validated); XCTAssertEqual(v(.contacted, other, ip).verdict, .inconclusive)
    }
    func testScreensBiometricsAndPages() {
        func f(_ t: String, _ place: String = "") -> Finding { Finding(id: t, title: t, detail: "", severity: .low, source: "s", locations: place.isEmpty ? [] : [place], check: Check.match(title: t, detail: "", cwes: [])) }
        for (t, w) in [("Biometric authentication without CryptoObject", "biometric:no_key"), ("Biometric key not invalidated on new enrollment", "biometric:new_prints"), ("Missing FLAG_SECURE", "screen:not_secure"), ("Sensitive content visible in app switcher", "screen:recents"),
                       ("Sensitive input kept in keyboard cache", "field:learned"), ("Autofill allowed on card field", "field:autofill")] {
            XCTAssertEqual(f(t).check, .trace, t); XCTAssertEqual(Watched.guess(f(t)), w); XCTAssertNotNil(Watched.flaws[w]); XCTAssertTrue(Watched.isNew(f(t)))
        }
        XCTAssertNotEqual(f("App takes a screenshot of other apps").check, .trace); XCTAssertEqual(Watched.guess(f("Uses AES in ECB mode")), "cipher:ecb")
        var box = BoxFeatures(trace: true); XCTAssertEqual(Judge.judge(f("Missing FLAG_SECURE"), analysis: .null, android: true, box: box).verdict, .notTested); box.screens = true; box.alter = true
        func v(_ x: Finding, _ events: String) -> Outcome { Judge.judge(x, analysis: JSONValue.parse(#"{"trace":{"main_watched":true,"events":[\#(events)]}}"#)!, android: true, box: box) }
        let pay = #"{"kind":"screen","flags":["not_secure","recents","sensitive"],"at":["com.shop.Pay.onPause"],"name":"com.shop.Pay"}"#, home = #"{"kind":"screen","flags":["not_secure"],"at":["com.shop.Home.onPause"],"name":"com.shop.Home"}"#, safe = #"{"kind":"screen","flags":[],"at":["com.shop.Safe.onPause"],"name":"com.shop.Safe"}"#
        XCTAssertEqual(v(f("Missing FLAG_SECURE", "com/shop/Pay.java:3"), pay).verdict, .validated); XCTAssertEqual(v(f("Missing FLAG_SECURE", "com/shop/Safe.java:3"), pay + "," + safe).verdict, .notReproduced)
        XCTAssertEqual(v(f("Missing FLAG_SECURE"), pay + "," + home).verdict, .validated); XCTAssertEqual(v(f("Missing FLAG_SECURE"), home).verdict, .partial); XCTAssertEqual(v(f("Missing FLAG_SECURE"), safe).verdict, .notReproduced)
        XCTAssertEqual(v(f("Missing FLAG_SECURE", "com/shop/Other.java:3"), pay).verdict, .partial); XCTAssertEqual(v(f("Sensitive content visible in app switcher"), home).verdict, .notReproduced)
        let card = #"{"kind":"field","flags":["learned"],"at":["com.shop.Pay.onPause"],"name":"card_number"}"#
        XCTAssertEqual(v(f("Keyboard cache enabled", "com/shop/Pay.java:3"), card).verdict, .validated); XCTAssertEqual(v(f("Keyboard cache enabled"), card).verdict, .partial); XCTAssertEqual(v(f("Autofill allowed"), card).verdict, .inconclusive)
        XCTAssertEqual(v(f("Biometric authentication without CryptoObject", "com/shop/Login.java:3"), #"{"kind":"biometric","flags":["no_key"],"at":["com.shop.Login.go"]}"#).verdict, .validated)
        var b = f("WebView functions", "com/shop/Help.java:9"); b.check = .bridge
        func page(_ url: String, _ flags: String) -> String { #"{"kind":"bridge_page","flags":[\#(flags)],"at":["com.shop.Help.open"],"name":"\#(url)","functions":["shopApi"]}"# }
        XCTAssertEqual(v(b, page("http://help.example.com", #""plain_http""#)).verdict, .validated); XCTAssertEqual(v(b, page("https://help.example.com", "")).verdict, .partial); XCTAssertTrue(v(b, page("https://help.example.com", "")).reason.contains("shopApi"))
        b.locations = ["com/shop/Else.java:1"]; XCTAssertEqual(v(b, page("http://help.example.com", #""plain_http""#)).verdict, .inconclusive)
    }
    func testRefusedConnections() {
        var f = Finding(id: "a", title: "No pinning", detail: "", severity: .high, source: "x"); f.check = .notPinned; f.hosts = ["pin.example.com"]
        func v(_ cert: String, _ row: String, _ more: String = "") -> Outcome {
            Judge.judge(f, analysis: JSONValue.parse(#"{"meta":{"lab_certificate":"\#(cert)"},"hosts":[\#(more)],"refusals":[{"host":"pin.example.com",\#(row)}]}"#)!, android: true)
        }
        XCTAssertEqual(v("system", #""refused":1,"how":"refused the certificate","let_through":3,"worked":true"#).verdict, .notReproduced)
        XCTAssertEqual(v("system", #""refused":1,"how":"refused the certificate","let_through":0"#).verdict, .notReproduced)
        XCTAssertEqual(v("system", #""refused":2,"how":"closed after seeing the certificate","let_through":3,"worked":true"#).verdict, .notReproduced)
        XCTAssertEqual(v("system", #""refused":2,"how":"closed after seeing the certificate","let_through":1,"worked":false"#).verdict, .inconclusive)
        XCTAssertEqual(v("user", #""refused":1,"how":"refused the certificate","let_through":3,"worked":true"#).verdict, .inconclusive)
        XCTAssertTrue(v("other", #""refused":1,"how":"refused the certificate","let_through":3"#).reason.contains("earlier setup"))
        XCTAssertEqual(v("system", #""refused":1,"how":"refused the certificate","let_through":1,"worked":true"#, #"{"host":"pin.example.com"}"#).verdict, .inconclusive)   // read at other times
        XCTAssertEqual(v("system", #""refused":2,"how":"TLS problem","let_through":1,"worked":true"#).verdict, .inconclusive)
        f.check = .cleartext   // a host nobody could read isn't a host nobody contacted
        XCTAssertTrue(v("system", #""refused":1,"how":"refused the certificate","let_through":3,"worked":true"#).verdict == .inconclusive)
        let p = Passing(JSONValue.parse(#"{"automatic":true,"asked_for":["b.com"],"kept_decrypted":["c.com"],"connections":[{"host":"a.com","refused":1,"let_through":2},{"host":"c.com","refused":1,"let_through":2},{"host":"d.com","refused":3}]}"#))
        XCTAssertEqual(["a.com", "b.com", "c.com", "d.com"].map(p.isPassed), [true, true, false, false])
        XCTAssertTrue(AgentRules.system(phone: "p", app: "a", passing: true).contains("pass_through")); XCTAssertFalse(AgentRules.system(phone: "p", app: "a").contains("pass_through"))
    }
    func testPlainHostElsewhereDoesNotValidate() {
        var f = Finding(id: "a", title: "Cleartext", detail: "", severity: .high, source: "x"); f.check = .cleartext; f.hosts = ["mine.com"]
        let a = JSONValue.parse(#"{"hosts":[{"host":"mine.com"}],"plain_http":{"count":1,"examples":["other.com/x"]}}"#)!
        XCTAssertEqual(Judge.judge(f, analysis: a, android: true).verdict, .notReproduced)
        f.hosts = []; XCTAssertEqual(Judge.judge(f, analysis: a, android: true).verdict, .inconclusive)
        f.hosts = ["evilmine.com"]; XCTAssertEqual(Judge.judge(f, analysis: a, android: true).verdict, .inconclusive)
    }
    func testMobSF() throws {
        let j = #"{"code_analysis":{"findings":{"android_hardcoded":{"metadata":{"cwe":"CWE-312: x","severity":"warning","description":"Files may contain hardcoded secrets"},"files":{"a.java":"1"}},"ok":{"metadata":{"severity":"good","description":"y"}}}},"manifest_analysis":{"manifest_findings":[{"rule":"x","title":"Activity <strong>A</strong> is exported","severity":"high","description":"d","component":["A"]}]}}"#
        let f = try ScanImport.parse(Data(j.utf8), fileName: "m.json")
        XCTAssertEqual(f.map(\.severity), [.high, .medium]); XCTAssertEqual(f[0].title, "Activity A is exported"); XCTAssertEqual(f[0].check, .exportedComponent)
        XCTAssertThrowsError(try ScanImport.parse(Data("{}".utf8), fileName: "x")); XCTAssertThrowsError(try ScanImport.parse(Data("<x>".utf8), fileName: "x"))
    }
    func testFrames() {
        let p = Phone(mcp: JSONValue.parse(#"{"name":"r","type":"android","serial":"S 1"}"#)!)!
        XCTAssertEqual(ScreenFrames.command(p), "adb -s 'S 1' exec-out screencap -p")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAC0lEQVR4nGNgwAcAAB4AAXsBnXkAAAAASUVORK5CYII=")!
        let f = ScreenFrames.decode(Data("[Warning] Multiple displays\n".utf8) + png, p)
        XCTAssertEqual(f, png); XCTAssertTrue(ScreenFrames.size(png)! == (2, 3))
        XCTAssertNil(ScreenFrames.decode(Data("error".utf8), p))
    }

    /// The whole local-model loop over real HTTP, against a stand-in server.
    func testLocalModelLoop() async throws {
        guard let url = ProcessInfo.processInfo.environment["FAKE_OPENAI"] else { throw XCTSkip("no server") }
        let d = DemoTransport(delay: 0.01), driver = Driver(name: "Fake", kind: .openAICompatible, baseURL: url, model: "m1")
        let models = await AgentRunner.models(driver, apiKey: nil); XCTAssertEqual(try models.get(), ["m1"])
        let runner = AgentRunner(driver: driver, transport: d, tools: try await LabTools(d), apiKey: "k")
        var got: [AgentEvent] = []
        for await e in runner.run(system: "s", prompt: "p") { got.append(e) }
        let whole = got.filter { if case .partial = $0 { return false }; return true }
        XCTAssertEqual(whole.count, 7, "\(got)"); XCTAssertGreaterThan(got.count, 8)
        XCTAssertEqual(got.last, .finished("saw 3 tools, 3 results"))
        // A tool the app manages itself is refused even if the model asks for it
        XCTAssertTrue(got.contains(.toolResult(name: "stop_capture", text: "There's no tool called stop_capture.", isError: true)))
        XCTAssertFalse(d.log.contains("tool:stop_capture"))
        var off = driver; off.baseURL = "http://127.0.0.1:9"
        if case .success = await AgentRunner.models(off, apiKey: nil) { XCTFail("should be off") }
    }

    @MainActor func connected(_ d: DemoTransport) async -> AppModel {
        let m = AppModel(base: temp(), secrets: Secrets()); await m.connect(using: d); return m
    }
    func testBoxVersion() {
        func v(_ s: String, _ status: Int32 = 0, _ e: String = "") -> BoxVersion? { BoxVersion(CommandResult(status: status, data: Data(s.utf8), error: e)) }
        let behind = v(#"{"event":"version","state":"behind","installed":"abcdef1234","installed_date":"2026-12-22","latest":"1234567890","latest_date":"2026-12-28","behind":2,"changes":["B","A"],"new":1}"#)
        XCTAssertEqual(behind?.title, "2 updates on GitHub"); XCTAssertEqual(behind?.canUpdate, true); XCTAssertEqual(behind?.changes, ["B", "A"])
        XCTAssertEqual(behind?.detail, "Installed: abcdef1, 2026-12-22. On GitHub: 1234567, 2026-12-28.")
        let docs = v(#"{"event":"version","state":"current","installed":"abcdef1234","installed_date":"2026-12-22","behind":1}"#)
        XCTAssertEqual(docs?.canUpdate, false); XCTAssertEqual(docs?.detail.contains("only to the Mac app or the docs"), true)
        XCTAssertEqual(v("", 2, "usage: lab-setup\nlab-setup: error: unrecognized arguments: --version")?.state, .tooOld)
        XCTAssertEqual(v(#"{"event":"version","state":"unreachable","message":"No network"}"#)?.canUpdate, false)
        XCTAssertEqual(v(#"{"event":"version","state":"unknown","latest":"1234567"}"#)?.canUpdate, true)
        XCTAssertNil(v("", 255, "timed out"))
    }
    @MainActor func testUpdatesTheBoxAndReconnects() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        while m.version == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(m.version?.state, .behind)
        func opened() -> Int { d.log.filter { $0 == "lab-mcp" }.count }
        let before = opened(), f = SetupFlow(m, .update), t = Task { await f.run() }
        while f.question == nil { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertFalse(f.installing); f.answer(.bool(true)); await t.value
        XCTAssertEqual(f.result?.ok, true); XCTAssertFalse(f.installing); XCTAssertNil(f.waiting); XCTAssertEqual(f.entries.last?.text, "Reconnected to the box.")
        XCTAssertEqual(m.link, .connected); XCTAssertEqual(opened(), before + 1); XCTAssertFalse(m.phones.isEmpty)
        while m.version == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(m.version?.state, .current); XCTAssertNil(m.message)
        // Turning it down leaves the connection alone
        let g = SetupFlow(m, .update), n = opened(), u = Task { await g.run() }
        while g.question == nil { try await Task.sleep(nanoseconds: 2_000_000) }
        g.answer(.bool(false)); await u.value
        XCTAssertEqual(g.result?.reason, "cancelled"); XCTAssertEqual(opened(), n)
    }
    func testReadsAttackPaths() throws {
        let m = AttackMap.example
        XCTAssertEqual(m.title, "Example Shop"); XCTAssertEqual(m.app, "com.example.shop"); XCTAssertEqual(m.version, "1.0")
        XCTAssertEqual(m.nodes.map(\.id), ["E1", "E2", "E3", "I1", "I2", "I3", "I4", "I5", "I6", "O1", "O2", "O3"]); XCTAssertEqual(m.edges.count, 12)
        XCTAssertEqual(m.node("I2")?.gives, "Choice of the addresses the app uses"); XCTAssertEqual(m.node("I2")?.zone, "Network"); XCTAssertEqual(m.node("O1")?.kind, .goal)
        XCTAssertEqual(m.chains.map(\.goal), ["O1", "O2", "O3"]); XCTAssertEqual(m.chains[1].issues, ["I2", "I3", "I5"]); XCTAssertEqual(m.chains[1].note("Final impact"), "What the app shows can be changed.")
        XCTAssertEqual(m.routes(m.chains[1]).map { $0.joined(separator: " ") }.sorted(), ["E2 I2 I3 I5 O2", "E2 I2 I3 O2", "E2 I3 I5 O2", "E2 I3 O2"])
        func p(_ id: String) -> AttackMap.Piece { m.pieces.first { $0.id == id }! }
        XCTAssertEqual(m.pieces.filter { !$0.isHandOff }.map(\.finding.check), [.notPinned, .cleartext, .notPinned, .rawSocket, .bridge, .deepLink])
        XCTAssertEqual(m.pieces.filter(\.isHandOff).map { $0.id + $0.node }, ["C1.1I1", "C1.2I1", "C2.1I2", "C2.2I5", "C3.1I6"])
        XCTAssertEqual(m.pieces.filter(\.isHandOff).map(\.finding.check), [.codeDownload, .codeLoaded, .httpAddress, .bridge, .deepLink])
        XCTAssertEqual(p("I1").finding.hosts, ["update.ads.example.net", "cdn.ads.example.net"]); XCTAssertEqual(p("I2").finding.hosts, ["dns.shop.example.com"]); XCTAssertEqual(p("I2").finding.severity, .high)
        XCTAssertEqual(try JSONDecoder().decode(AttackMap.self, from: JSONEncoder().encode(m)), m)
        var other = m; other.add(triage: [.object(["rule": .string("network/no-ssl-pinning"), "evidence": .string("HAR 1 GET a.example.com/x\nHAR 2 b.example.com\nHAR 3 c.example.com\nalso decrypted: z.example.org")])], file: m.files[1])
        let f = other.pieces.first { $0.id == "I1" }!.finding; XCTAssertEqual(f.hosts, ["a.example.com", "b.example.com", "c.example.com"])
        func pin(_ h: String) -> Verdict { Judge.judge(f, analysis: JSONValue.parse(#"{"hosts":[{"host":""# + h + #""}]}"#)!, android: true).verdict }
        XCTAssertEqual(pin("a.example.com"), .validated); XCTAssertEqual(pin("b.example.com"), .partial); XCTAssertEqual(pin("z.example.org"), .inconclusive)
        // A graph and nothing else still gives a path for each objective
        let bare = try AttackMap.read(Data("# Thing\n```mermaid\ngraph LR\nE1((Outside)) --> I1[Weak spot]\nI1 --> O1[Goal]\n```".utf8), fileName: "x.md")
        XCTAssertEqual(bare.chains.map(\.title), ["Goal"]); XCTAssertEqual(bare.routes(bare.chains[0]), [["E1", "I1", "O1"]]); XCTAssertEqual(bare.node("E1")?.title, "Outside")
        XCTAssertThrowsError(try AttackMap.read(Data("# Notes\nnothing".utf8), fileName: "notes.md"))
        XCTAssertEqual(PathChecks.hosts("com.example.app.Main, Foo.java:12, 6.1.1, https://a.example.com/x api.k.example.cn x109 classes.dex"), ["a.example.com", "api.k.example.cn"])
    }
    func testPathStandings() {
        var m = AttackMap.example
        func run(_ v: [String: Verdict], _ t: Double) -> RunRecord {
            var r = RunRecord(kind: .validation, label: "", app: m.app, phone: "p", driver: "You", prompt: ""); r.started = Date(timeIntervalSince1970: t)
            r.outcomes = v.map { k, v in Outcome(finding: m.pieces.first { $0.id == k }!.finding, verdict: v, reason: k) }; return r
        }
        var s = PathState(m, runs: []); XCTAssertEqual(s.best("C1")?.standing, .open); XCTAssertEqual(s.best("C1")?.summary, "Nothing proven yet")
        let first = run(["I1": .validated, "C1.1": .validated, "C1.2": .partial, "I6": .notReproduced, "I2": .validated, "C2.1": .validated, "I3": .validated], 100)
        s = PathState(m, runs: [first])
        XCTAssertEqual(s.best("C1")?.summary, "2 of 3 proven, 1 partly"); XCTAssertEqual(s.verdict(node: "I1", chain: "C1"), .partial)
        // One way through C2 doesn't need the bridge, so the path is valid without it
        XCTAssertEqual(s.best("C2")?.standing, .valid); XCTAssertEqual(s.best("C2")?.nodes, ["E2", "I3", "O2"]); XCTAssertEqual(s.best(nil)?.chain, "C2")
        XCTAssertEqual(s.best("C3")?.standing, .blocked("shop:// dispatcher")); XCTAssertEqual(s.chains.map(\.chain.id), ["C2", "C1", "C3"])
        XCTAssertNil(s.verdict(edge: m.edges[0])); XCTAssertEqual(s.verdict(edge: m.edges.first { $0.id == "I3>O2" }!), .validated)
        // A later run that settles something counts; one that couldn't tell doesn't undo it
        s = PathState(m, runs: [first, run(["C1.2": .validated, "I1": .inconclusive], 200)]); XCTAssertEqual(s.best("C1")?.standing, .valid); XCTAssertEqual(s.results["C1.2"]?.date, Date(timeIntervalSince1970: 200))
        s = PathState(m, runs: [first, run(["I3": .notReproduced], 200)]); XCTAssertEqual(s.best("C2")?.standing, .blocked("No pinning on the shop's hosts"))
        m.manual["I6"] = .init(verdict: .validated, note: "read the code"); s = PathState(m, runs: [first]); XCTAssertEqual(s.verdict(node: "I6"), .partial); XCTAssertEqual(s.results["I6"]?.byHand, true)
        m.choose(.hardcodedSecret, for: "C2.2"); m.add(triage: AttackMap.triage(m.files[1].data)!.rows, file: m.files[1]); XCTAssertEqual(m.pieces.first { $0.id == "C2.2" }?.finding.check, .hardcodedSecret)
    }
    func testHandOffJudging() {
        func j(_ c: Check, _ hosts: [String], _ a: String, detail: String = "", android: Bool = true) -> Verdict {
            Judge.judge(Finding(id: "x", title: "t", detail: detail, severity: .low, source: "s", hosts: hosts, check: c), analysis: JSONValue.parse(a)!, android: android, box: BoxFeatures(handoffs: true)).verdict
        }
        let all = DemoTransport.handoffs.line
        XCTAssertEqual(j(.codeDownload, ["cdn.ads.example.net"], all), .validated); XCTAssertEqual(j(.codeDownload, [], all), .partial); XCTAssertEqual(j(.codeDownload, ["other.example.com"], all), .inconclusive); XCTAssertEqual(j(.codeDownload, [], "{}"), .inconclusive)
        XCTAssertEqual(j(.codeLoaded, ["cdn.ads.example.net"], all), .validated); XCTAssertEqual(j(.codeLoaded, ["cdn.ads.example.net"], all, detail: "loaded without a signature check"), .partial)
        XCTAssertEqual(j(.codeLoaded, ["other.example.com"], all), .inconclusive); XCTAssertEqual(j(.codeLoaded, [], all), .partial); XCTAssertEqual(j(.codeLoaded, [], #"{"loaded_code":[]}"#), .inconclusive); XCTAssertEqual(j(.codeLoaded, [], "{}"), .inconclusive); XCTAssertEqual(j(.codeLoaded, [], all, android: false), .notTested)
        XCTAssertEqual(j(.httpAddress, ["dns.shop.example.com"], all), .validated); XCTAssertEqual(j(.httpAddress, [], all.replacingOccurrences(of: #""also_in_dns":false"#, with: #""also_in_dns":true"#)), .partial); XCTAssertEqual(j(.httpAddress, ["a.example.org"], all), .inconclusive)
        XCTAssertEqual(j(.rawSocket, ["push.shop.example.com"], all), .validated); XCTAssertEqual(j(.rawSocket, ["push.shop.example.com"], all.replacingOccurrences(of: #""readable":true"#, with: #""readable":false"#)), .notReproduced); XCTAssertEqual(j(.rawSocket, ["x.example.org"], all), .partial)
        XCTAssertEqual(Judge.judge(Finding(id: "x", title: "", detail: "", severity: .low, source: "", check: .codeLoaded), analysis: .null, android: true).verdict, .notTested)
    }
    func testStoppedCallsAndPlantedData() {
        let box = BoxFeatures(facts: true, handoffs: true, alter: true, trace: true, guarded: true)
        func j(_ c: Check, _ watch: String?, _ a: String, at: [String] = ["src/com/x/Pay.java:12"], rule: String = "", fact: Fact? = nil, android: Bool = true, title: String = "t") -> Outcome {
            var f = Finding(id: "x", title: title, detail: "", severity: .low, source: "s", locations: at, check: c, rule: rule, fact: fact); f.watch = watch
            return Judge.judge(f, analysis: JSONValue.parse(a)!, android: android, box: box)
        }
        func e(_ kind: String, _ marker: Bool, _ cls: String = "com.x.Pay", blocked: Bool = true) -> String { #"{"trace":{"guarded":true,"events":[{"kind":"\#(kind)","flags":["attempt"],"at":["\#(cls).run"],"marker":\#(marker)\#(blocked ? #","blocked":true"# : "")}]}}"# }
        XCTAssertEqual(j(.trace, "sms", e("sms", true)).verdict, .validated); XCTAssertEqual(j(.trace, "sms", e("sms", false)).verdict, .partial); XCTAssertTrue(j(.trace, "sms", e("sms", true)).reason.contains("lab stopped the call"))
        XCTAssertEqual(j(.trace, "reset:attempt", e("reset", false)).verdict, .validated); XCTAssertEqual(j(.trace, "reset:attempt", e("reset", false, "com.x.Other")).verdict, .inconclusive); XCTAssertEqual(j(.trace, "sms", e("call", true)).verdict, .inconclusive)
        XCTAssertEqual(j(.trace, "component", e("component", false, blocked: false)).verdict, .partial)
        func w(_ kind: String, _ flag: String, _ more: String = "", at: String = "com.x.Pay.run") -> String { #"{"trace":{"events":[{"kind":"\#(kind)","flags":["\#(flag)"],"at":["\#(at)"],"marker":false\#(more)}]}}"# }
        let mem = w("memory", "write_exec", #","module":"libpay.so""#, at: "native.libpay.so")
        XCTAssertEqual(j(.trace, "memory:write_exec", mem, at: ["lib/arm64/libpay.so"]).verdict, .validated); XCTAssertEqual(j(.trace, "memory:write_exec", mem, at: ["lib/arm64/libother.so"]).verdict, .inconclusive); XCTAssertEqual(j(.trace, "memory:write_exec", mem, at: []).verdict, .partial)
        XCTAssertEqual(j(.trace, "memory:explicit", "{}").verdict, .notReproduced); XCTAssertEqual(j(.trace, "view:touch_covered", w("view", "touch_covered")).verdict, .validated)
        XCTAssertEqual(j(.trace, "ldap:anonymous", #"{"long_connections":[{"host":"a.example.com:389","anonymous_ldap":true}]}"#).verdict, .validated); XCTAssertEqual(j(.trace, "ldap:anonymous", #"{"long_connections":[]}"#).verdict, .inconclusive)
        func pf(_ s: String) -> Verdict { j(.appFact, nil, #"{"app_facts":{"facts":{"protection":{\#(s)}}}}"#, fact: .privateFrameworks, android: false).verdict }
        XCTAssertEqual(pf(#""private_frameworks":["App"]"#), .validated); XCTAssertEqual(pf(#""private_frameworks":[]"#), .notReproduced); XCTAssertEqual(pf(""), .inconclusive)
        let ip = #"{"server_addresses":{"203.0.113.7":["a.example.com"]}}"#
        XCTAssertEqual(j(.contacted, nil, ip, at: ["203.0.113.7"]).verdict, .validated); XCTAssertEqual(j(.contacted, nil, ip, at: ["203.0.113.70"]).verdict, .inconclusive)
        func p(_ kind: String, _ plain: Bool = false, _ place: String = "traffic") -> String { #"{"private_data":{"looked_for":["contact","marker"],"seen":[{"kind":"\#(kind)","form":"plain","in":"\#(place)","host":"a.example.com","part":"body","plain_http":\#(plain)}]}}"# }
        XCTAssertEqual(j(.privateData, "contact", p("contact")).verdict, .validated); XCTAssertEqual(j(.privateData, "contact", p("location")).verdict, .inconclusive); XCTAssertEqual(j(.privateData, "call", p("contact")).verdict, .inconclusive)
        XCTAssertEqual(j(.privateData, "marker", p("marker")).verdict, .inconclusive); XCTAssertEqual(j(.privateData, "marker:network", p("marker", true)).verdict, .validated); XCTAssertEqual(j(.privateData, "marker", p("marker", false, "log")).verdict, .partial)
        let ios = #"{"app_facts":{"facts":{"default_file_protection":"","protection":{"keychain_always":["App"],"uses_keychain":["App"],"files_unprotected":[]}}}}"#
        XCTAssertEqual(j(.appFact, "keychain", ios, fact: .dataProtection, android: false).verdict, .partial); XCTAssertEqual(j(.appFact, "keychain:unused", ios, fact: .dataProtection, android: false).verdict, .notReproduced)
        XCTAssertEqual(j(.appFact, nil, ios, rule: "x", fact: .dataProtection).verdict, .notTested)
        // Nothing dangerous is suggested unless it's being stopped
        var f = Finding(id: "x", title: "Remote text messages", detail: "", severity: .high, source: "s", check: .trace); f.watch = "sms"
        var s = RunSpec(); s.kind = .validation; s.alter = true; s.findings = [f]
        let off = AppModel.validationPrompt(s, probe: true), on = AppModel.validationPrompt(s, probe: true, guarded: true)
        XCTAssertFalse(off.contains("Remote text messages")); XCTAssertTrue(off.contains("Don't try to make the app reset")); XCTAssertTrue(on.contains("Remote text messages")); XCTAssertTrue(on.contains("stopped before Android acts"))
    }
    @MainActor func testGuardsAndPlants() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var f = Finding(id: "x", title: "Remote text messages", detail: "", severity: .high, source: "s", check: .trace); f.watch = "sms"
        var s = RunSpec(); s.kind = .validation; s.phone = "pixel"; s.app = "com.example.shop"; s.driver = .claude; s.alter = true
        var c = Finding(id: "c", title: "Contacts", detail: "", severity: .low, source: "s", check: .privateData); c.watch = "contact"
        s.findings = [f, c]
        await m.start(s); let r = try XCTUnwrap(m.runs.first)
        XCTAssertTrue(d.log.contains("tool:plant_entries")); XCTAssertTrue(r.prompt.contains("stopped before Android acts")); XCTAssertTrue(m.store.transcript(r).contains { $0.text.contains("recorded and stopped") })
    }
    func testWatchedCalls() throws {
        let box = BoxFeatures(probe: true, facts: true, handoffs: true, alter: true, trace: true)
        func j(_ c: Check, _ watch: String?, _ a: String, title: String = "t", at: [String] = ["src/com/x/Pay.java:12"], rule: String = "", code: String? = nil, hosts: [String] = []) -> Verdict {
            var f = Finding(id: "x", title: title, detail: "", severity: .low, source: "s", locations: at, hosts: hosts, check: c, rule: rule, code: code); f.watch = watch
            return Judge.judge(f, analysis: JSONValue.parse(a)!, android: true, box: box).verdict
        }
        func e(_ s: String) -> String { #"{"trace":{"events":["# + s + "]}}" }
        let ecb = e(#"{"kind":"cipher","flags":["ecb"],"at":["com.lib.Wrap.go","com.x.Pay$1.run"],"marker":false}"#)
        XCTAssertEqual(j(.trace, "cipher:ecb", ecb), .validated); XCTAssertEqual(j(.weakCrypto, nil, ecb, title: "Uses ECB mode"), .validated); XCTAssertEqual(j(.trace, "cipher:ecb", ecb, at: ["src/com/x/Other.java:1"]), .inconclusive)
        XCTAssertEqual(j(.trace, "cipher:ecb", ecb, at: []), .partial); XCTAssertEqual(j(.trace, "hash:weak", ecb), .inconclusive); XCTAssertEqual(j(.trace, "cipher:ecb", "{}"), .inconclusive)
        let sql = #"{"kind":"sql","flags":[],"at":["com.x.Pay.find"],"marker":false}"#
        XCTAssertEqual(j(.trace, "sql", e(sql)), .partial); XCTAssertEqual(j(.trace, "sql", e(sql + "," + sql.replacingOccurrences(of: "false", with: "true"))), .validated); XCTAssertEqual(j(.trace, "sql", e(sql.replacingOccurrences(of: "false", with: "true")), at: ["src/com/x/Other.java:1"]), .partial)
        let p = #"{"private_data":{"looked_for":["location","android_id"],"files_read":true,"seen":[{"kind":"location","form":"plain","in":"traffic","host":"a.example.com","plain_http":false},{"kind":"marker","form":"plain","in":"log"}],"storage":{"plain_databases":["m.db"],"encrypted_databases":[],"plain_preferences":[]}}}"#
        let lat = "Landroid/location/Location;->getLatitude()D"
        XCTAssertEqual(j(.privateData, "any:https", p, code: lat), .validated); XCTAssertEqual(j(.privateData, "any:http", p, code: lat), .inconclusive); XCTAssertEqual(j(.privateData, nil, p), .partial)
        XCTAssertEqual(j(.privateData, nil, p, code: "getMacAddress()"), .inconclusive); XCTAssertEqual(j(.logs, nil, p), .partial)
        XCTAssertEqual(j(.storage, nil, p, title: "Unencrypted database"), .validated); XCTAssertEqual(j(.storage, nil, p, title: "Unencrypted shared preferences"), .inconclusive)
        XCTAssertEqual(j(.storage, nil, p.replacingOccurrences(of: #""plain_databases":["m.db"],"encrypted_databases":[]"#, with: #""plain_databases":[],"encrypted_databases":["m.db"]"#), title: "Unencrypted database"), .notReproduced)
        let u = #"{"untrusted":{"hosts":[{"host":"a.example.com"}],"plain_http":{"hosts":{}}}}"#
        XCTAssertEqual(j(.weakTLS, nil, u, hosts: ["a.example.com"]), .validated); XCTAssertEqual(j(.weakTLS, nil, u), .partial); XCTAssertEqual(j(.weakTLS, nil, u.replacingOccurrences(of: #""hosts":{}"#, with: #""hosts":{"a.example.com":1}"#)), .inconclusive); XCTAssertEqual(j(.weakTLS, nil, "{}"), .inconclusive)
        let list = try RuleList.read(Data(#"{"name":"n","rules":[{"rule":"r","check":"trace","watch":"sql"}]}"#.utf8))
        XCTAssertEqual(list.apply(to: [Finding(id: "x", title: "t", detail: "", severity: .low, source: "s", rule: "r")])[0].watch, "sql")
        XCTAssertTrue(AgentRunner.claudeCommand(system: "", useTools: true, maxTurns: 1, blocked: AgentRules.managedByApp).contains("mcp__lab__start_trace"))
    }
    @MainActor func testWatchesAndTriesUntrusted() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var s = RunSpec(); s.kind = .validation; s.phone = "pixel"; s.app = "com.example.shop"; s.driver = .claude
        s.findings = [Finding(id: "a", title: "Trust manager", detail: "", severity: .high, source: "s", check: .weakTLS), Finding(id: "b", title: "ECB", detail: "", severity: .low, source: "s", check: .weakCrypto), Finding(id: "c", title: "PII", detail: "", severity: .low, source: "s", check: .privateData)]
        await m.start(s); let r = try XCTUnwrap(m.runs.first)
        XCTAssertEqual(d.log.filter { $0 == "tool:start_capture" }.count, 2); XCTAssertEqual(d.log.filter { $0 == "tool:stop_capture" }.count, 2); XCTAssertEqual(d.log.filter { $0 == "tool:start_trace" }.count, 2)   // and once more, because a host refused the certificate
        XCTAssertEqual(r.outcomes.first { $0.id == "a" }?.verdict, .partial); XCTAssertTrue(m.store.fileList(r).contains { $0.lastPathComponent == "untrusted.json" })
    }
    // MARK: Skills, local models, generated paths

    func testSkills() async throws {
        let s = try Skill.read("---\nname: triage\ndescription: >\n  Finds paths\n  in scans\n---\n# Title\nDo it.", fileName: "SKILL.md")
        XCTAssertEqual(s.name, "triage"); XCTAssertEqual(s.about, "Finds paths in scans"); XCTAssertEqual(s.text, "# Title\nDo it.")
        XCTAssertEqual(try Skill.read("# Plain one\nText", fileName: "a.md").name, "Plain one"); XCTAssertThrowsError(try Skill.read("---\nname: x\n---\n", fileName: "a.md"))
        XCTAssertEqual(try Skill.read(s.markdown, fileName: "x").about, s.about)
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), k = d.appendingPathComponent("my skill")
        for f in ["references", "scripts"] { try FileManager.default.createDirectory(at: k.appendingPathComponent(f), withIntermediateDirectories: true) }
        try Data(s.markdown.utf8).write(to: k.appendingPathComponent("SKILL.md")); try Data("more".utf8).write(to: k.appendingPathComponent("references/a.md")); try Data("run".utf8).write(to: k.appendingPathComponent("scripts/x.py"))
        try Data("secret".utf8).write(to: d.appendingPathComponent("outside.md")); try FileManager.default.createSymbolicLink(at: k.appendingPathComponent("references/link.md"), withDestinationURL: d.appendingPathComponent("outside.md"))
        let f = try await Skill.open(k)
        XCTAssertEqual(f.files, [.init(path: "references/a.md", text: "more")]); XCTAssertEqual(f.skipped, ["scripts/x.py"]); XCTAssertTrue(f.block.contains("more")); XCTAssertFalse(f.block.contains("secret"))

        // Reached by another name, as a Mac's temporary folder is, and zipped with its folder or without
        let alias = d.appendingPathComponent("alias"); try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: k)
        XCTAssertEqual(try Skill.folder(alias, name: "x").files, f.files)
        for (n, from, what) in [("a.skill", d, "my skill"), ("b.skill", k, ".")] {
            let z = await runProcess("/bin/sh", ["-c", "cd \"$1\" && python3 -m zipfile -c \"$2\" \"$3\"", "sh", from.path, d.appendingPathComponent(n).path, what], timeout: 30); guard z.ok else { continue }
            let s = try await Skill.open(d.appendingPathComponent(n)); XCTAssertEqual(s.name, "triage"); XCTAssertTrue(s.files.contains(.init(path: "references/a.md", text: "more"))); XCTAssertEqual(s.skipped, ["scripts/x.py"])
        }

        let m = await AppModel(base: d.appendingPathComponent("app"), secrets: Secrets())
        _ = await m.importSkills([k]); let first = await m.skills[0].id
        _ = await m.importSkills([k]); let n = await m.skills.count, again = await m.skills[0].id
        XCTAssertEqual(n, 1); XCTAssertEqual(first, again)
        let other = await AppModel(base: d.appendingPathComponent("app"), secrets: Secrets()); await other.load()
        let kept = await other.skills.map(\.name); XCTAssertEqual(kept, ["triage"])
        await other.remove(other.skills[0]); let gone = await AppModel.readSkills(other.skillFolder); XCTAssertTrue(gone.isEmpty)
    }
    @MainActor func testSkillInATest() async throws {
        let demo = DemoTransport(delay: 0.001), m = AppModel(base: temp(), secrets: Secrets()); await m.connect(using: demo)
        var s = RunSpec(); s.phone = "pixel"; s.app = "com.example.shop"; s.driver = .claude; s.skill = Skill(name: "Shopper", text: "Visit the basket."); m.save(s.skill!)
        await m.start(s)
        let r = try XCTUnwrap(m.active.first)
        XCTAssertEqual(r.record.setup?.skillName, "Shopper"); XCTAssertTrue(r.transcript.contains { $0.title == "Skill: Shopper" && $0.text.contains("Visit the basket.") })
        XCTAssertTrue(demo.log.contains { $0.contains("claude -p") && $0.contains("mcp__lab__app_file_overview") })   // kept away from it
        m.remove(m.skills[0]); let l = await m.rerun(r.record); XCTAssertNil(l); XCTAssertTrue(m.message?.contains("Shopper") == true)
    }
    func testClaudeModelNames() {
        let c = AgentRunner.claudeCommand(model: "sonnet", system: "s", useTools: false, maxTurns: 1)
        XCTAssertTrue(c.contains("'--model' 'sonnet'") || c.contains("--model sonnet")); XCTAssertTrue(c.contains("DISABLE_MODEL_ACCESS_FALLBACK=1")); XCTAssertFalse(AgentRunner.claudeCommand(system: "s", useTools: false, maxTurns: 1).contains("--model"))
        XCTAssertTrue(ClaudeModel.isName("opus[1m]")); XCTAssertTrue(ClaudeModel.isName(ClaudeModel.mythos)); for bad in ["--help", "a b", "x;y", "Opus", ""] { XCTAssertFalse(ClaudeModel.isName(bad)) }
        XCTAssertTrue(ClaudeModel.fits("sonnet", "claude-sonnet-5-6")); XCTAssertFalse(ClaudeModel.fits("fable", "claude-opus-4-8")); XCTAssertTrue(ClaudeModel.fits("", "claude-opus-5-6")); XCTAssertTrue(ClaudeModel.fits("claude-opus-5-5", "claude-opus-5-5-20260901")); XCTAssertFalse(ClaudeModel.fits("claude-opus-5-5", "claude-opus-5-6"))
        var p = ClaudeStream(); func a(_ m: String) -> String { #"{"type":"assistant","message":{"model":"\#(m)","content":[{"type":"text","text":"hi"}]}}"# }
        XCTAssertEqual(p.events(a("claude-fable-5-2")), [.model("claude-fable-5-2"), .text("hi")]); XCTAssertEqual(p.events(a("claude-fable-5-2")), [.text("hi")]); XCTAssertEqual(p.events(a("<synthetic>")), [.text("hi")]); XCTAssertEqual(p.events(a("claude-opus-4-8")).first, .model("claude-opus-4-8"))
    }
    @MainActor func testClaudeModelPerUse() async throws {
        let base = temp(), demo = DemoTransport(delay: 0.001), kept = AppModel(base: base, secrets: Secrets())
        kept.claudeModels[ModelUse.paths.rawValue] = "opus"; kept.addClaude("claude-opus-5-5"); kept.addClaude("rm -rf"); XCTAssertNotNil(kept.message)
        let again = AppModel(base: base, secrets: Secrets()); XCTAssertEqual(again.claudeModel(.paths), "opus"); XCTAssertEqual(again.otherClaude, ["claude-opus-5-5"]); XCTAssertEqual(again.claudeModel(.capture), ""); XCTAssertEqual(again.claudeModel(.summaries), ClaudeModel.same)
        again.claudeModels["sorting"] = "claude-opus-5-5"; again.removeClaude("claude-opus-5-5"); XCTAssertEqual(again.claudeModel(.sorting), "")

        let m = AppModel(base: temp(), secrets: Secrets()); await m.connect(using: demo)
        m.claudeModels = ["capture": "sonnet", "summaries": "haiku", "paths": "opus"]
        var s = RunSpec(); s.phone = "pixel"; s.app = "com.example.shop"; s.driver = .claude; s.prompt = "Look around."; await m.start(s)
        func models() -> [String] { demo.log.filter { $0.contains("claude -p") || $0.contains("'claude' '-p'") }.map { l in ["sonnet", "haiku", "opus"].first { l.contains("--model' '\($0)'") || l.contains("--model \($0)") } ?? "-" } }
        XCTAssertEqual(models(), ["sonnet", "haiku"]); let r = try XCTUnwrap(m.active.first?.record); XCTAssertEqual(r.driver, "Claude (Sonnet)"); XCTAssertEqual(r.setup?.model, "sonnet")
        // Running it again keeps its model, whatever is chosen by then
        m.claudeModels["capture"] = "opus"; m.claudeModels["summaries"] = nil
        let l = await m.rerun(r); await l?.task?.value; XCTAssertEqual(Array(models().suffix(2)), ["sonnet", "sonnet"])
        var q = PathRequest(); q.scans = [("a.txt", Data("com.example.shop.Page.open".utf8))]; let j = m.generate(q, with: .claude); await j?.task?.value; XCTAssertEqual(models().last, "opus"); XCTAssertTrue(m.maps.first.map { String(decoding: $0.files[0].data, as: UTF8.self).contains("Written by Claude (Opus)") } ?? false)
    }
    func testFileKinds() {
        func k(_ s: String, _ n: String = "f") -> ScanDigest { ScanDigest.read(Data(s.utf8), name: n, limit: 8000) }
        let perms = k("PERMISSION,STATUS,DESCRIPTION\nandroid.permission.CAMERA,dangerous,takes pictures\n", "a.csv"); XCTAssertTrue(perms.kind.hasPrefix("a table of 1 rows with PERMISSION, STATUS")); XCTAssertEqual(perms.text, "- PERMISSION: android.permission.CAMERA; STATUS: dangerous; DESCRIPTION: takes pictures")
        let issues = k("NO,ISSUE,SEVERITY,STANDARDS,FILES\n1,Weak hash,warning,CWE-327,com/x/A.java\n2,Raw SQL,high,CWE-89,com/x/B.java\n"); XCTAssertEqual(issues.findings, 2); XCTAssertTrue(issues.text.contains("Raw SQL")); XCTAssertTrue(issues.text.contains("com/x/B.java"))
        let mob = k(#"{"package_name":"com.x.shop","version_name":"2.0","code_analysis":{"findings":{"weak_hash":{"files":{"com/x/A.java":"3"},"metadata":{"severity":"warning","description":"MD5"}}}},"exported_activities":["com.x.Open"],"browsable_activities":{"com.x.Link":{"schemes":["shop://"],"hosts":["go"]}},"permissions":{"android.permission.CAMERA":{"status":"dangerous"}},"urls":[{"urls":["http://a.example.com/x?k=SECRET"],"path":"com/x/N.java"}],"secrets":["key: SECRET"]}"#)
        XCTAssertEqual(mob.app, "com.x.shop"); XCTAssertEqual(mob.findings, 1); for w in ["com.x.Open", "com.x.Link [shop:// go]", "android.permission.CAMERA", "http://a.example.com/x in com/x/N.java"] { XCTAssertTrue(mob.text.contains(w), w) }; XCTAssertFalse(mob.text.contains("SECRET"))
        // A capture with a DNS answer, a TLS hello, and readable text on a raw port
        let classic = Data(base64Encoded: "1MOyoQIABAAAAAAAAAAAAP//AABlAAAAAAAAAAAAAABOAAAATgAAAEUAAE4AAAAAQBEAAAgICAgKAAACADUTiAA6AAAAAYGAAAEAAQAAAAAEcHVzaAdleGFtcGxlA2NvbQAAAQABwAwAAQABAAAACQAEXQECAwAAAAAAAAAAdAAAAHQAAABFAAB0AAAAAEAGAAAKAAACXQkJCZxAAbsAAAAAAAAAAFAYAQEAAAAAFgMBAAABAAAAAwMHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwAAAhMBAQAAGAAAABQAEgAAD2FwaS5leGFtcGxlLmNvbQAAAAAAAAAAOwAAADsAAABFAAA7AAAAAEAGAAAKAAACXQECA5xBFGYAAAAAAAAAAFAYAQEAAAAASEVMTE8gdG9rZW49U0VDUkVUCg==")!
        let ng = Data(base64Encoded: "Cg0NChwAAABNPCsaAQAAAP//////////HAAAAAEAAAAUAAAAZQAAAAAAAAAUAAAABgAAAHAAAAAAAAAAAAAAAAAAAABOAAAATgAAAEUAAE4AAAAAQBEAAAgICAgKAAACADUTiAA6AAAAAYGAAAEAAQAAAAAEcHVzaAdleGFtcGxlA2NvbQAAAQABwAwAAQABAAAACQAEXQECAwAAcAAAAAYAAACUAAAAAAAAAAAAAAAAAAAAdAAAAHQAAABFAAB0AAAAAEAGAAAKAAACXQkJCZxAAbsAAAAAAAAAAFAYAQEAAAAAFgMBAAABAAAAAwMHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwAAAhMBAQAAGAAAABQAEgAAD2FwaS5leGFtcGxlLmNvbZQAAAAGAAAAXAAAAAAAAAAAAAAAAAAAADsAAAA7AAAARQAAOwAAAABABgAACgAAAl0BAgOcQRRmAAAAAAAAAABQGAEBAAAAAEhFTExPIHRva2VuPVNFQ1JFVAoAXAAAAA==")!
        for d in [classic, ng] {
            let c = ScanDigest.read(d, name: "x", limit: 4000); XCTAssertEqual(c.kind, "a packet capture, 3 packets")
            XCTAssertTrue(c.text.hasPrefix("- push.example.com (93.1.2.3), TCP port 5222: readable text"), c.text); XCTAssertTrue(c.text.contains("api.example.com, TCP port 443: TLS")); XCTAssertFalse(c.text.contains("SECRET"))
        }
        XCTAssertNotNil(Capture.read(classic.prefix(150))); XCTAssertTrue(ScanDigest.read(Data([0x50, 0x4B, 3, 4, 0, 0, 0, 0]), name: "x.zip", limit: 100).kind.contains("can't be read"))
        // Short files leave their room to the long one
        let long = (0..<4000).map { "row \($0) of something, 1" }.joined(separator: "\n")
        let both = ScanDigest.read(all: [("a.csv", Data(("NAME,N\n" + long).utf8)), ("b.csv", Data("X,Y\n1,2\n".utf8))], limit: 20_000); XCTAssertGreaterThan(both[0].digest.text.count, 17_000); XCTAssertLessThan(both.map(\.digest.text.count).reduce(0, +), 20_200); XCTAssertEqual(both[1].digest.text, "- X: 1; Y: 2")
    }
    func testUsage() {
        var p = ClaudeStream(); _ = p.events(#"{"type":"system","subtype":"init","claude_code_version":"2.1.358"}"#)
        let e = p.events(#"{"type":"result","subtype":"success","is_error":false,"result":"hi","num_turns":3,"duration_api_ms":4500,"total_cost_usd":0.25,"usage":{"input_tokens":1,"output_tokens":1},"modelUsage":{"a":{"inputTokens":100,"outputTokens":20,"cacheReadInputTokens":900,"cacheCreationInputTokens":50,"thinkingTokens":5},"b":{"inputTokens":10,"outputTokens":2,"cacheReadInputTokens":0,"cacheCreationInputTokens":0}}}"#)
        guard case .usage(let u)? = e.first else { return XCTFail() }
        XCTAssertEqual(u.read, 1060); XCTAssertEqual(u.output, 22); XCTAssertEqual(u.dollars, 0.25); XCTAssertEqual(u.modelSeconds, 4.5); XCTAssertEqual(u.about, "Claude Code 2.1.358"); XCTAssertEqual(e.last, .finished("hi"))
        XCTAssertNil(Usage.openAI(nil).read); let o = Usage.openAI(JSONValue.parse(#"{"prompt_tokens":100,"completion_tokens":7,"prompt_tokens_details":{"cached_tokens":60}}"#)); XCTAssertEqual(o.read, 100); XCTAssertEqual(o.cacheRead, 60); XCTAssertEqual((o + o).output, 14)
        let c = AgentRunner.claudeCommand(plain: true, system: "S", useTools: false, maxTurns: 1); for w in ["CLAUDE_CODE_DISABLE_AUTO_MEMORY=1", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "--setting-sources", "--disable-slash-commands", "--no-session-persistence", "--system-prompt"] { XCTAssertTrue(c.contains(w), w) }
    }
    func testScoring() throws {
        var key = AnswerKey(app: "x"); key.weaknesses = [.init(id: "A", name: "help", any: [["help.shop.example.com"]]), .init(id: "B", name: "bridge", any: [["addjavascriptinterface"], ["bridge"]]), .init(id: "L", name: "loader", any: [["com.nowhere", "loader"]])]
        key.routes = [.init(id: "r1", name: "help to bridge", works: true, needs: ["A", "B"]), .init(id: "r2", name: "loader", works: false, needs: ["L"]), .init(id: "r3", name: "never found", works: true, needs: ["A", "L"])]
        XCTAssertEqual(try AnswerKey.read(JSONEncoder().encode(key)), key); XCTAssertThrowsError(try AnswerKey.read(Data("{}".utf8)))
        var s = Study(name: "s"); s.contexts = [.init(name: "scan", files: [.init(name: "a")]), .init(name: "app", withApp: true)]; s.contexts[0].dollars = 10; s.contexts[0].minutes = 30; s.models = [.init(driver: UUID(), label: "M"), .init(driver: UUID(), label: "N")]; s.rounds = 2; s.key = key
        var g = Seeded(state: 1); s.plan(using: &g); XCTAssertEqual(s.trials.count, 8); XCTAssertEqual(Set(s.trials.prefix(4).map(\.round)), [1]); XCTAssertEqual(Set(s.trials.prefix(4).map { "\($0.context)\($0.model)" }).count, 4)
        XCTAssertNotNil(s.missing); s.appName = "a.apk"; XCTAssertNil(s.missing)
        let map = try PathWriter.make(DemoTransport.paths, request: PathRequest(), seen: "com.example.shop.Page.open help.shop.example.com", known: ("", ""), by: "M").map
        var met = Metrics(); met.seconds = 120; met.usage.input = 1000; met.usage.output = 100; met.usage.dollars = 0.5
        let mine = s.trials.indices.filter { s.trials[$0].context == s.contexts[0].id && s.trials[$0].model == s.models[0].id }
        s.trials[mine[0]].map = map; s.trials[mine[0]].metrics = met; s.trials[mine[1]].problem = "No usable answer"; s.trials[mine[1]].metrics = met
        let sc = Score(s.trials[mine[0]], key); XCTAssertEqual(sc.found, ["r1"]); XCTAssertEqual(sc.decoys, ["r2"]); XCTAssertEqual(sc.weaknesses, ["A", "B", "L"]); XCTAssertEqual(sc.precision, 0.5)
        let t = try XCTUnwrap(Tally.all(s).first); XCTAssertEqual(Tally.all(s).count, 1)
        // The run without an answer still cost something and found nothing
        XCTAssertEqual(t.runs, 2); XCTAssertEqual(t.failed, 1); XCTAssertEqual(t.found, 0.5); XCTAssertEqual(t.dollarsPer, 1); XCTAssertEqual(t.minutesPer, 4); XCTAssertEqual(t.tokensPer, 2200); XCTAssertEqual(t.allDollarsPer, 21); XCTAssertEqual(t.allMinutesPer, 64); XCTAssertLessThanOrEqual(t.low, 0.5); XCTAssertGreaterThanOrEqual(t.high, 0.5)
        s.trials[mine[0]].rulings["C1"] = .wrong; XCTAssertEqual(Score(s.trials[mine[0]], key).found, []); XCTAssertEqual(Score(s.trials[mine[0]], key).wrong, 1)
        s.trials[mine[0]].metrics?.usage = Usage(); XCTAssertNil(Tally.all(s)[0].dollars)   // not counted isn't free
        let rows = s.csv.split(separator: "\n"); XCTAssertEqual(rows.count, 3); XCTAssertEqual(Set(rows.map { $0.filter { $0 == "," }.count }).count, 1); XCTAssertFalse(s.csv.contains("help.shop"))
        if let d = FileManager.default.contents(atPath: "/tmp/mkey.json"), let r = FileManager.default.contents(atPath: "/tmp/mpaths.md"), let h = FileManager.default.contents(atPath: "/tmp/mtriage.html") {   // a real key, if there is one
            let k = try AnswerKey.read(d); var m = try AttackMap.read(r, fileName: "a.md"); m.add(triage: AttackMap.triage(h)!.rows, file: .init(name: "h", data: h))
            let got = Set(m.chains.flatMap { c in m.routes(c).compactMap { k.route($0.filter { m.node($0)?.kind == .issue }, in: m) } }); print("PATHS KEY missed", Set(k.routes.map(\.id)).subtracting(got).sorted(), "weak", Set(k.weaknesses.map(\.id)).subtracting(m.nodes.flatMap { Array(k.matches($0.id, in: m)) }).sorted())
        }
    }
    /// Tables saved from a web page are padded with spaces, and a bare list of packages isn't a list of issues.
    func testPaddedTablesAndSoftwareLists() throws {
        let pad = String(repeating: " ", count: 150), files = (1...20).map { "defpackage/a\($0).java" }
        let api = ScanDigest.read(Data(("API,FILES\n\"Dexloading\",\"Show Files" + pad + files.joined(separator: pad) + "\"\n").utf8), name: "x.csv", limit: 9000)
        XCTAssertEqual(api.text, "- API: Dexloading; FILES: " + files.joined(separator: ", "))
        let issues = ScanDigest.read(Data(("NO,ISSUE,SEVERITY,FILES\n1,\"Detects or  prevents\",high,\"Show Files" + pad + files.joined(separator: pad) + "\"\n").utf8), name: "x.csv", limit: 9000)
        XCTAssertEqual(issues.findings, 1); XCTAssertTrue(issues.text.contains("Detects or  prevents")); XCTAssertTrue(issues.text.contains("a20.java")); XCTAssertFalse(issues.text.contains("Show Files"))
        let parts = #"[{"id":1,"bom_ref":"pkg:maven/g/okhttp@4","evidence":{"identity":[]},"component":{"bom_ref":"x","properties":{"name":"okhttp","group":"g","version":"4","purl":"pkg:maven/g/okhttp@4"},"vulnerabilities":[{"cve_id":"CVE-2021-1","vulnerability":{"ratings":[{"severity":"high"}]}}]}},{"id":2,"bom_ref":"y","component":{"properties":{"name":"okio","purl":"pkg:maven/g/okio"},"vulnerabilities":[]}}]"#
        let b = ScanDigest.read(Data(parts.utf8), name: "s.json", limit: 5000)
        XCTAssertEqual(b.text, "- Known flaw CVE-2021-1 (high) in okhttp\n- g okhttp 4\n- okio"); XCTAssertEqual(b.findings, 0)
        XCTAssertThrowsError(try ScanImport.parse(Data(parts.utf8), fileName: "s.json"))
        XCTAssertEqual(ScanDigest.read(Data(#"{"log":{"entries":[]}}"#.utf8), name: "t", limit: 100).text, "(No requests were recorded.)")
    }
    /// One JSON file with findings, chains and the graph.
    func testPathResult() throws {
        let j = #"""
        {"app":{"name":"Shop","package":"com.example.shop","version":"2.1 (versionCode 7)"},
         "findings":[{"id":"F1","rank":1,"title":"Help page over plain HTTP","component":"com.example.shop.Help","root_cause":"Loads http://help.shop.example.com","evidence":["Help.onCreate: 'http://help.shop.example.com/'"],"severity":"Critical","validation_status":"Plausible","gives":"The page"},
                     {"id":"F2","rank":2,"title":"Application is debuggable","component":"Manifest","root_cause":"debuggable=true","evidence":["AndroidManifest.xml"],"severity":"Low"},
                     {"id":"F3","rank":3,"title":"Exported activity Pay opens without a login","component":"com.example.shop.Pay, exported","root_cause":"No check","evidence":["AndroidManifest.xml: exported=true"],"severity":"Medium"},
                     {"id":"F4","rank":10,"title":"On no path","severity":"High"}],
         "chains":[{"id":"C1","rank":1,"short":"From the network","objective_node":"O1","links":["F1","F3"],"impact_level":"High","status":"Supported","prerequisites":"A shared network"},
                   {"id":"C2","rank":2,"short":"From another app","objective_node":"O1","links":["F2","F3"]},{"id":"C3","short":"Leads nowhere","objective_node":"O1","links":["F4"]}],
         "graph":{"nodes":[{"id":"E1","kind":"attacker","label":"On the network"},{"id":"E2","kind":"attacker","label":"Other app"},{"id":"I1","kind":"finding","finding":"F1","rank":1,"label":"Help page"},{"id":"I2","kind":"finding","finding":"F2","rank":2,"label":"Debuggable build"},{"id":"I3","kind":"finding","finding":"F3","rank":3,"label":"Pay screen"},{"id":"O1","kind":"objective","label":"A payment"}],
                  "edges":[{"from":"E1","to":"I1","chains":["C1"]},{"from":"E2","to":"I2","chains":["C2"]},{"from":"E2","to":"I3","chains":["C2"]},{"from":"I1","to":"I3","chains":["C1"]},{"from":"I2","to":"I3","chains":["C2"]},{"from":"I3","to":"O1","chains":["C1","C2"]},{"from":"I3","to":"missing"}]},
         "validation_plan":[{"chain":"C1","transition":"position to #1","condition":"It leaves over plain HTTP"},{"chain":"C1","transition":"#1 to #3","condition":"The page can open it"},{"chain":"C2","transition":"#2 or #1 to #3","condition":"x"},{"chain":"C9","transition":"#1 to #2","condition":"x"}]}
        """#
        let m = try AttackMap.read(Data(j.utf8), fileName: "r.json")
        XCTAssertEqual([m.title, m.app, m.version], ["Shop", "com.example.shop", "2.1"]); XCTAssertEqual(m.chains.map(\.id), ["C1", "C2"])
        // E2 to I3 belongs to C2 only, so it's no way into C1
        XCTAssertEqual(m.routes(m.chains[0]), [["E1", "I1", "I3", "O1"]]); XCTAssertEqual(m.routes(m.chains[1]).count, 2)
        func p(_ id: String) -> AttackMap.Piece { m.pieces.first { $0.id == id }! }
        XCTAssertEqual(p("I1").finding.check, .cleartext); XCTAssertEqual(p("I1").finding.hosts, ["help.shop.example.com"]); XCTAssertEqual(p("I1").finding.severity, .high); XCTAssertEqual(p("I1").claim, "Plausible")
        XCTAssertEqual(p("I3").finding.check, .exportedComponent)
        XCTAssertEqual([p("C1.1"), p("C1.2"), p("C2.1")].map(\.node), ["I1", "I1", "I2"]); XCTAssertEqual(p("C1.1").finding.check, .cleartext); XCTAssertNil(p("C1.2").finding.check); XCTAssertEqual(p("C1.2").title, "Help page to Pay screen"); XCTAssertEqual(p("C1.1").finding.context, "A shared network")
        XCTAssertEqual(m.pieces.count, 6); XCTAssertEqual(try JSONDecoder().decode(AttackMap.self, from: JSONEncoder().encode(m)), m)
        XCTAssertThrowsError(try AttackMap.read(Data(#"{"a":1}"#.utf8), fileName: "x.json")) { XCTAssertTrue($0.localizedDescription.contains("isn't an attack path result")) }
        XCTAssertThrowsError(try AttackMap.read(Data(#"{"findings":[],"chains":[],"graph":{"nodes":[],"edges":[]},"no_chains_reason":"Nothing links up."}"#.utf8), fileName: "x.json")) { XCTAssertTrue($0.localizedDescription.contains("Nothing links up")) }
    }
    /// Noting which model answered must not read a run's record while changing it. On a Mac that stops the whole app.
    @MainActor func testNotingTheModel() {
        var r = RunRecord(kind: .validation, label: "l", app: "com.example.app", phone: "p", driver: "Claude", prompt: ""); r.setup = RunSetup()
        let run = LiveRun(r), m = AppModel(base: temp(), secrets: Secrets())
        for n in ["claude-opus-5-6", "claude-opus-5-6", "claude-sonnet-5-6"] { m.answering(n, asked: "", run) }
        XCTAssertEqual(run.record.setup?.models, ["claude-opus-5-6", "claude-sonnet-5-6"])
        run.record.setup = nil; m.answering("claude-opus-5-6", asked: "", run); XCTAssertNil(run.record.setup)
    }
    /// A study made before the price could be left out still opens, and a paid scan never looks free.
    func testPriceLeftOut() throws {
        var c = Study.Context(name: "Paid", withApp: true); c.minutes = 12
        XCTAssertNil(try JSONDecoder().decode(Study.Context.self, from: JSONEncoder().encode(c)).unpriced)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(c), as: UTF8.self).contains("unpriced"))
        c.unpriced = true
        var s = Study(name: "s"); s.contexts = [c]; s.models = [.init(driver: UUID(), label: "M")]; s.rounds = 1; s.plan()
        s.trials[0].problem = "x"
        XCTAssertTrue(s.csv.contains(",paid (price left out),12.0000,"))
    }
    @MainActor func testStudyRuns() async throws {
        let base = temp(), demo = DemoTransport(delay: 0.001), m = AppModel(base: base, secrets: Secrets()); await m.connect(using: demo)
        let scan = temp().appendingPathComponent("secret-scanner-name.csv"); try FileManager.default.createDirectory(at: scan.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("ISSUE,SEVERITY,FILES\nHelp over HTTP,high,com.example.shop.Page.open\n".utf8).write(to: scan)
        var s = Study(name: "My study"); s.contexts = [.init(name: "Scanner A")]; s.models = [.init(driver: Driver.claude.id, model: "sonnet", label: "Sonnet"), .init(driver: Driver.claude.id, model: "opus", label: "Opus"), .init(driver: UUID(), label: "Gone")]; s.rounds = 1; m.save(s)
        await m.addFiles([scan], to: s.contexts[0].id, in: s.id); XCTAssertTrue(m.study(s.id)!.contexts[0].files[0].kind.contains("1 scanner findings"))
        let j = try XCTUnwrap(m.run(s.id)); await j.task?.value
        let now = try XCTUnwrap(m.study(s.id)); XCTAssertEqual(now.trials.filter(\.isDone).count, 2, j.detail); XCTAssertTrue(j.detail.contains("Gone")); XCTAssertTrue(now.trials.filter(\.isDone).allSatisfy { $0.findings == 1 && $0.metrics != nil && $0.map != nil })
        let asked = demo.log.filter { $0.contains("claude -p") }; XCTAssertFalse(asked.contains { $0.contains("secret-scanner-name") || $0.contains("Scanner A") }); XCTAssertEqual(Set(asked.compactMap { l in l.range(of: "Run [0-9A-F-]{36}", options: .regularExpression).map { String(l[$0]) } }).count, 2)
        XCTAssertTrue(m.maps.isEmpty)   // a study's answers don't fill the Attack Paths page
        let todo = m.toJudge(now); XCTAssertEqual(todo.count, 2); let id = try XCTUnwrap(m.addRoute(s.id, name: "Help page", works: true)); for t in todo { m.rule(s.id, trial: t.trial, chain: t.chain, .route(id)) }
        XCTAssertTrue(m.toJudge(m.study(s.id)!).isEmpty); XCTAssertEqual(Tally.all(m.study(s.id)!).map(\.found), [1, 1])
        let again = AppModel(base: base, secrets: Secrets()); await again.load(); XCTAssertEqual(again.studies.first?.trials.filter(\.isDone).count, 2)
        var w = Written(); w.problem = "You've hit your session limit"; w.metrics.usage.output = 50; XCTAssertFalse(w.isResult); w.problem = "Stopped after 90 steps without finishing."; XCTAssertTrue(w.isResult); w.problem = "HTTP 400"; w.metrics.usage.output = 0; XCTAssertFalse(w.isResult)
    }
    func testAnswerObject() {
        XCTAssertNotNil(PathWriter.object("Sure {not json} ```json\n{\"a\":\"}\\\"{\",\"paths\":[]}\n```")); XCTAssertNil(PathWriter.object("{\"paths\":[")); XCTAssertNil(PathWriter.object("none"))
        XCTAssertEqual(PathWriter.places("see com.x.Shop.pay and Pay.java, api.example.com, a word."), ["com.x.Shop.pay", "Pay.java", "api.example.com"])
    }
    func testMakePaths() throws {
        var r = PathRequest(); r.scans = [("scan.json", Data())]
        let seen = "com.example.shop.Page.open http://help.shop.example.com/a WebView.addJavascriptInterface"
        let made = try PathWriter.make(DemoTransport.paths, request: r, seen: seen, known: ("com.example.shop", "1.0"), by: "M"), m = made.map
        XCTAssertEqual(m.app, "com.example.shop"); XCTAssertEqual(m.version, "1.0"); XCTAssertEqual(m.chains.count, 1); XCTAssertEqual(m.routes(m.chains[0]).count, 2)
        XCTAssertEqual(m.pieces.first { $0.id == "I1" }?.finding.check, .cleartext); XCTAssertEqual(m.pieces.first { $0.id == "I1" }?.finding.hosts, ["help.shop.example.com"]); XCTAssertEqual(m.pieces.first { $0.id == "I2" }?.finding.check, .bridge)
        XCTAssertEqual(made.notes.count, 1); XCTAssertTrue(made.notes[0].contains("Invented loader")); XCTAssertFalse(made.notes[0].contains("Help page"))
        // What it writes can be read back like any other report
        let again = try AttackMap.read(m.files[0].data, fileName: "x.md"); XCTAssertEqual(again.chains, m.chains); XCTAssertEqual(AttackMap.triage(m.files[1].data)?.rows.count, 3)
        func bad(_ a: String, _ b: String) -> String { do { _ = try PathWriter.make(DemoTransport.paths.replacingOccurrences(of: a, with: b), request: r, seen: seen, known: ("", ""), by: "M"); return "" } catch { return error.localizedDescription } }
        XCTAssertTrue(bad("[\"net\",\"w1\"", "[\"w1\",\"w2\"").contains("start with an attacker")); XCTAssertTrue(bad("[\"net\",\"w1\"", "[\"net\",\"w9\"").contains("isn't in \"weaknesses\"")); XCTAssertTrue(bad("\"goal\":\"g1\"", "\"goal\":\"g2\"").contains("goal"))
    }
    func testDigests() {
        let har = #"{"log":{"entries":[{"request":{"method":"GET","url":"http://a.example.com/p?token=SECRET","headers":[{"name":"Cookie","value":"SECRET"}]},"response":{"status":200,"content":{"mimeType":"text/html; x"}}}]}}"#
        let h = ScanDigest.read(Data(har.utf8), name: "x.har", limit: 5000); XCTAssertTrue(h.text.contains("http://a.example.com, 1 requests\n  GET /p 200 text/html")); XCTAssertFalse(h.text.contains("SECRET"))
        let b = ScanDigest.read(Data(#"{"bomFormat":"CycloneDX","components":[{"name":"okhttp","version":"3.1"}]}"#.utf8), name: "b", limit: 500); XCTAssertEqual(b.text, "- okhttp 3.1")
        let f = (0..<400).map { Finding(id: "\($0)", title: "Issue \($0 % 50)", detail: "d", severity: $0 % 50 == 7 ? .high : .low, source: "s", locations: ["a/B.java:\($0)"], rule: "r\($0 % 50)") }
        let l = ScanDigest.list(f, 20_000), t = l.text; XCTAssertEqual(l.findings, 400); XCTAssertEqual(l.kinds, 50); XCTAssertTrue(l.isCut); XCTAssertTrue(t.hasPrefix("- [High] Issue 7")); XCTAssertTrue(t.contains("Issue 49")); XCTAssertLessThan(t.count, 21_000)
        XCTAssertTrue(ScanDigest.read(Data("hello".utf8), name: "x.txt", limit: 100).kind.contains("unknown kind"))
    }
    @MainActor func testGenerate() async throws {
        let demo = DemoTransport(delay: 0.001), m = AppModel(base: temp(), secrets: Secrets()); await m.connect(using: demo)
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("shop \(UUID().uuidString).apk"); try Data("x".utf8).write(to: app)
        var r = PathRequest(); XCTAssertNil(m.generate(r, with: .claude)); r.app = app; r.prompt = "Look at the help page."
        var shown = ""
        let j = try XCTUnwrap(m.generate(r, with: .claude) { shown = $0 }); await j.task?.value
        // The simulated model's first answer is unusable, so this also covers asking again
        XCTAssertEqual(j.state, .done, j.detail); XCTAssertEqual(m.maps.first?.id, shown); XCTAssertEqual(m.maps.first?.chains.count, 1); XCTAssertTrue(j.log.contains { $0.title == "Correction" })
        let asked = demo.log.filter { $0.contains("claude -p") }; XCTAssertEqual(asked.count, 2)
        XCTAssertTrue(asked[0].contains("mcp__lab__ui_tree")); XCTAssertFalse(asked[0].contains("mcp__lab__app_file_overview"))   // may only read the app
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        m.export(m.maps[0], to: out); m.export(m.maps[0], to: out); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 2)   // a folder each
    }
    @MainActor func testBotdev() async throws {
        XCTAssertEqual(LocalServer.sizes(memory: 64 << 30), [16, 24, 32, 48, 64]); XCTAssertEqual(LocalServer.arguments(size: 64, port: 8080), ["run", "64gb"]); XCTAssertEqual(LocalServer.arguments(size: nil, port: 9000, preview: true), ["run", "--port", "9000", "--dry-run"])
        XCTAssertEqual(LocalServer.plain("a\u{1B}[32mb\u{1B}[0m\n10%\r50%\rdone\n"), "ab\ndone\n")
        guard FileManager.default.fileExists(atPath: "/usr/bin/python3") else { throw XCTSkip("needs python3") }
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // Stands in for botdev: a parent that starts its server as a child, like a command that manages a runtime
        let py = d.appendingPathComponent("serve.py")
        try Data(#"""
        import http.server, json, sys
        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def say(self, o):
                b = json.dumps(o).encode(); self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
            def do_GET(self): self.say({"data": [{"id": "big-model"}]})
            def do_POST(self):
                self.rfile.read(int(self.headers["Content-Length"])); self.say({"choices": [{"message": {"content": "", "tool_calls": [{"id": "1", "function": {"name": "press_button", "arguments": "{}"}}]}}]})
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """#.utf8).write(to: py)
        let tool = d.appendingPathComponent("botdev"), port = Int.random(in: 20000..<40000)
        try Data("#!/bin/bash\ncase \"$*\" in *--dry-run*) echo \"plan $*\";; stop) ;; *16gb*) echo 'not enough memory'; exit 1;; *) echo 'loading weights'; sleep 1; /usr/bin/python3 \(py.path) \(port); esac\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let s = LocalServer(folders: [d.path], settle: 5), base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let m = AppModel(base: base, secrets: Secrets(), localServer: s)
        XCTAssertTrue(m.drivers.contains(where: \.isBotdev))
        var b = Driver.botdev; b.baseURL = "http://127.0.0.1:\(port)/v1"; m.save(b, apiKey: nil)
        var st = await m.check(b); XCTAssertEqual(st, .unavailable("No model is loaded."))
        let plan = await s.preview(size: 64, b); XCTAssertEqual(plan, "plan run 64gb --port \(port) --dry-run")
        func until(_ ok: () -> Bool) async { for _ in 0..<150 where !ok() { try? await Task.sleep(nanoseconds: 100_000_000) } }
        m.loadLocal(size: 16); await until { if case .failed = s.state { return true }; return false }
        XCTAssertEqual(s.state, .failed("botdev stopped before the model was ready.")); XCTAssertEqual(s.output, "not enough memory")
        m.loadLocal(size: 64); await until { s.state == .on("big-model") && s.callsTools != nil }
        XCTAssertEqual(s.state, .on("big-model")); XCTAssertEqual(s.callsTools, true); XCTAssertEqual(m.driverStates[b.id], .ready("big-model")); XCTAssertEqual(m.drivers.first(where: \.isBotdev)?.model, "big-model")
        let key = await m.apiKey(b); XCTAssertEqual(key, "local")
        await m.unloadLocal(); XCTAssertEqual(s.state, .off)
        guard case .failure = await AgentRunner.models(b, apiKey: nil) else { return XCTFail("still serving") }
        // Removed once, it isn't put back
        m.remove(b); XCTAssertFalse(AppModel(base: base, secrets: Secrets(), localServer: s).drivers.contains(where: \.isBotdev))
        st = await AppModel(base: d.appendingPathComponent("n"), secrets: Secrets(), localServer: LocalServer(folders: [])).check(b); XCTAssertEqual(st, .unavailable("Not installed on this Mac."))
    }
    func testPageObjectsAndRestarts() {
        func f(_ c: Check, _ loc: String, _ code: String = "", watch: String? = nil) -> Finding { var x = Finding(id: "x", title: "t", detail: "", severity: .low, source: "s", hosts: [], check: c); x.locations = [loc]; x.code = code; x.watch = watch; return x }
        func j(_ x: Finding, _ a: String) -> Outcome { Judge.judge(x, analysis: JSONValue.parse(a)!, android: true, box: BoxFeatures(handoffs: true, alter: true, trace: true)) }
        let a = #"{"altered":[{"kind":"page_opened","in_app":true},{"kind":"report","from":"lab page","ran":true,"objects":[{"name":"shop","functions":["pay"]}]}],"trace":{"main_watched":true,"events":[{"kind":"web","flags":["bridge"],"name":"shop","object":"com.x.Shop$1","at":["com.x.Main.a"]}]}}"#
        XCTAssertEqual(j(f(.bridge, "src/com/x/Main.java:4", #"w.addJavascriptInterface(this, "shop");"#), a).verdict, .validated)
        XCTAssertEqual(j(f(.bridge, "src/com/x/Main.java:4", #"w.addJavascriptInterface(this, "news");"#), a).verdict, .inconclusive)
        XCTAssertEqual(j(f(.bridge, "src/com/x/Main.java:4", "w.addJavascriptInterface(this, str);"), a).verdict, .inconclusive)
        XCTAssertEqual(j(f(.bridge, "src/com/x/Shop.java:9", "@JavascriptInterface"), a).verdict, .validated)
        XCTAssertEqual(j(f(.bridge, "src/com/x/News.java:9", "@JavascriptInterface"), a).verdict, .inconclusive)
        func t(_ watched: Bool) -> String { #"{"trace":{"main_watched":\#(watched),"events":[{"kind":"hash","flags":["weak"],"algorithm":"SHA1","at":["com.x.e.d"]}]}}"# }
        XCTAssertEqual(j(f(.trace, "com.x.e.d(SourceFile:5)", watch: "hash:weak"), t(false)).verdict, .validated)
        let gone = j(f(.trace, "com.x.m.e(SourceFile:3)", watch: "hash:weak"), t(false)); XCTAssertEqual(gone.verdict, .inconclusive); XCTAssertTrue(gone.reason.contains("restarted"))
        XCTAssertFalse(j(f(.trace, "com.x.m.e(SourceFile:3)", watch: "hash:weak"), t(true)).reason.contains("restarted"))
    }
    func testCraftedInput() {
        func j(_ c: Check, _ altered: String, more: String = "", detail: String = "", hosts: [String] = []) -> Verdict {
            Judge.judge(Finding(id: "x", title: "t", detail: detail, severity: .low, source: "s", hosts: hosts, check: c), analysis: JSONValue.parse(#"{"altered":["# + altered + "]" + more + "}")!, android: true, box: BoxFeatures(handoffs: true, alter: true)).verdict
        }
        let open = #"{"kind":"report","from":"changed page","objects":[{"name":"shop","functions":["pay"]}]}"#
        XCTAssertEqual(j(.bridge, open + #",{"kind":"page","place":"help.example.com/a","plain_http":true}"#), .validated); XCTAssertEqual(j(.bridge, open + #",{"kind":"page","place":"help.example.com/a","plain_http":false}"#), .partial)
        func phone(_ s: String) -> Verdict { Judge.judge(Finding(id: "x", title: "t", detail: "", severity: .low, source: "s", hosts: ["cdn.example.com"], check: .codeLoaded), analysis: JSONValue.parse(#"{"altered":["# + s + "]}")!, android: false, box: BoxFeatures(handoffs: true, alter: true)).verdict }
        XCTAssertEqual(phone(#"{"kind":"download","place":"cdn.example.com/a.js","reported_to":["m.example.com"]}"#), .partial); XCTAssertEqual(phone(#"{"kind":"download","place":"cdn.example.com/a.js","reported_to":[]}"#), .inconclusive); XCTAssertEqual(phone(""), .notTested)
        let page = #"{"kind":"report","from":"lab page","ran":true,"objects":[{"name":"shop","functions":["pay"]}]}"#
        XCTAssertEqual(j(.bridge, page), .validated); XCTAssertEqual(j(.bridge, #"{"kind":"report","from":"lab page","ran":true,"objects":[]}"#), .inconclusive); XCTAssertEqual(j(.bridge, #"{"kind":"page_opened","in_app":true},{"kind":"report","from":"lab page","ran":true,"objects":[]}"#), .notReproduced)
        XCTAssertEqual(j(.bridge, page.replacingOccurrences(of: "lab page", with: "changed page")), .partial); XCTAssertEqual(j(.bridge, #"{"kind":"page_opened"}"#), .inconclusive); XCTAssertEqual(j(.bridge, ""), .inconclusive)
        let doc = #"{"kind":"report","from":"xlsx document","ran":true}"#, opened = #","probes":[{"request":{"op":"document"},"document_opened":true,"file":"p"}]"#
        XCTAssertEqual(j(.testDocument, doc), .validated); XCTAssertEqual(j(.testDocument, doc, detail: "reads files"), .partial); XCTAssertEqual(j(.testDocument, doc + "," + doc.replacingOccurrences(of: "true}", with: #"true,"file_read":true}"#), detail: "reads files"), .validated)
        XCTAssertEqual(j(.testDocument, "", more: opened), .inconclusive)
        let blind = #"{"kind":"report","from":"html document","ran":true,"objects":[]}"#
        XCTAssertEqual(j(.testDocument, blind, detail: "reaches app functions"), .notReproduced); XCTAssertEqual(j(.testDocument, blind.replacingOccurrences(of: "[]", with: #"[{"name":"shop"}]"#), detail: "reaches app functions"), .validated)
        XCTAssertEqual(j(.testDocument, doc + #",{"kind":"report","from":"html document","ran":true,"file_read":false}"#, detail: "reads files"), .notReproduced)
        let served = #"{"kind":"download","place":"cdn.example.net/u.jar","md5":"aa","hash_updated":true,"signed":false}"#, ran = #","loaded_code":[{"path":"/d/u.jar","md5":"aa","seen_in":"l"}]"#
        XCTAssertEqual(j(.codeLoaded, served, more: ran, detail: "loaded without a signature check", hosts: ["cdn.example.net"]), .validated)
        XCTAssertEqual(j(.codeLoaded, served.replacingOccurrences(of: #""signed":false"#, with: #""signed":true"#), more: ran, hosts: ["cdn.example.net"]), .partial)
        XCTAssertEqual(j(.codeLoaded, served, more: ran.replacingOccurrences(of: "aa", with: "bb"), hosts: ["cdn.example.net"]), .inconclusive)
        // Another file from the same server, or a finding that names no server, isn't proof
        XCTAssertEqual(j(.codeLoaded, served, more: ran, detail: "GET https://cdn.example.net/other.jar", hosts: ["cdn.example.net"]), .inconclusive)
        // A report may cut the file's name short
        XCTAssertEqual(j(.codeLoaded, served, more: ran, detail: "GET https://cdn.example.net/...jar", hosts: ["cdn.example.net"]), .validated)
        XCTAssertEqual(j(.codeLoaded, served, more: ran, detail: "GET https://cdn.example.net/u.jar", hosts: ["cdn.example.net"]), .validated)
        XCTAssertEqual(j(.codeLoaded, served, more: ran), .partial)
        // An attack path report gives the calls, not a file. Another class's key says nothing about it
        func key(_ code: String) -> Verdict { Watched.judge(Finding(id: "x", title: "A constant key protects stored values", detail: "", severity: .low, source: AttackMap.source, locations: ["shop/util/AES.java:17"], check: .weakCrypto, code: code),
            JSONValue.parse(#"{"trace":{"events":[{"kind":"cipher","flags":["text_key"],"at":["com.shop.utils.a.e","com.shop.utils.a.d"]}]}}"#)!, android: true).verdict }
        XCTAssertEqual(key("stack: com.shop.utils.a.e < utils.a.d : SecretKeySpec"), .validated); XCTAssertEqual(key("stack: com.shop.utils.a.eb < x"), .inconclusive); XCTAssertEqual(key("stack: com.shop.utils.b.e < x"), .inconclusive)
        XCTAssertEqual(PathChecks.handOff("The API connection accepts a certificate the phone does not trust"), .weakTLS)
        // Models only get these tools when the test has them turned on
        XCTAssertTrue(AgentRunner.claudeCommand(system: "", useTools: true, maxTurns: 1).contains("mcp__lab__alter_replies"))
        XCTAssertFalse(AgentRunner.claudeCommand(system: "", useTools: true, maxTurns: 1, blocked: AgentRules.managedByApp).contains("alter_replies"))
        var s = RunSpec(); s.kind = .validation; s.findings = AttackMap.example.pieces.map(\.finding)
        XCTAssertFalse(AppModel.validationPrompt(s, probe: true).contains("plant_file")); s.alter = true; XCTAssertTrue(AppModel.validationPrompt(s, probe: true).contains("plant_file"))
        XCTAssertNil(try JSONDecoder().decode(RunSetup.self, from: Data(#"{"prompt":"","recordScreen":false,"resetApp":false,"turnOffAfter":false,"uninstallAfter":false}"#.utf8)).alter)
    }
    func testPathLayout() {
        let m = AttackMap.example, l = PathLayout(m), at = Dictionary(uniqueKeysWithValues: l.boxes.map { ($0.id, $0) })
        XCTAssertEqual(l.boxes.count, 12); XCTAssertEqual(l.lines.count, 12)
        for e in m.edges { XCTAssertLessThan(at[e.from]!.x, at[e.to]!.x) }
        for a in l.boxes { for b in l.boxes where a.id < b.id && a.x == b.x { XCTAssertGreaterThanOrEqual(abs(a.y - b.y), PathLayout.box.height) } }
        for b in l.boxes { XCTAssert(b.y >= PathLayout.box.height / 2 && b.y <= l.height - PathLayout.box.height / 2 && b.x < l.width) }
        XCTAssertEqual(PathLayout(m, only: ["E2", "I1", "O1"]).boxes.count, 3); XCTAssertEqual(PathLayout(m, only: []).boxes, [])
        // A circle in the report mustn't hang the window
        let loop = try! AttackMap.read(Data("```mermaid\ngraph LR\nE1 --> I1\nI1 --> I2\nI2 --> I1\nI2 --> O1\nI1[a]:::stage\nO1[g]:::goal\nE1[e]:::entry\n```".utf8), fileName: "l.md"); XCTAssertEqual(PathLayout(loop).lines.count, 4)
    }
    @MainActor func testTestsAnAttackPath() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d), dir = temp(); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let md = dir.appendingPathComponent("a.md"), page = dir.appendingPathComponent("b.html")
        try Data(AttackMap.exampleReport.utf8).write(to: md); try Data(AttackMap.examplePage.utf8).write(to: page)
        let alone = await m.importPaths([page]); XCTAssertNil(alone); XCTAssertEqual(m.message?.contains("triage page"), true); m.message = nil
        let id = await m.importPaths([page, md]); let map = try XCTUnwrap(m.maps.first); XCTAssertEqual(map.id, id); XCTAssertEqual(map.files.count, 2); XCTAssertNil(m.message)
        m.prepare(map, chain: "C1"); XCTAssertEqual(m.bench.on, Set(map.pieces(in: map.chains[0]).map(\.finding.id))); XCTAssertEqual(m.draft.app, "com.example.shop")
        var s = m.draft; s.phone = "pixel"; s.driver = .claude; s.findings = m.bench.chosen; s.reports = m.bench.reports
        await m.start(s); let run = try XCTUnwrap(m.runs.first)
        XCTAssertEqual(d.log.filter { $0 == "tool:loaded_code" }.count, 2); XCTAssert(d.log.contains("tool:stop_app"))
        XCTAssert(run.prompt.contains("A trusted certificate; the app started with network access.")); XCTAssertEqual(run.reports.count, 2)
        let state = PathState(map, runs: m.runs); XCTAssertEqual(state.results["C1.1"]?.verdict, .validated); XCTAssertEqual(state.results["C1.2"]?.verdict, .validated)
        if let o = ProcessInfo.processInfo.environment["DEMO_LAYOUT"] {
            m.prepare(map); s.findings = m.bench.chosen; await m.start(s)
            let st = PathState(map, runs: m.runs), l = PathLayout(map), b = st.best(nil)
            print("DEMO best \(b?.nodes ?? []) \(b?.summary ?? "")"); for c in st.chains { print("DEMO \(c.chain.id) \(c.best?.summary ?? "")") }; for (k, r) in st.results.sorted(by: { $0.key < $1.key }) { print("DEMO \(k) \(r.verdict.rawValue) \(r.reason)") }
            let j = JSONValue.object(["w": .number(l.width), "h": .number(l.height), "lead": .array((b?.edges ?? []).map { .string($0) }), "on": .array((b?.nodes ?? []).map { .string($0) }), "standing": .string(b?.standing == .valid ? "valid" : "open"),
                "boxes": .array(l.boxes.map { x in let n = map.node(x.id)!, all = map.pieces(of: n.id); return .object(["id": .string(x.id), "x": .number(x.x), "y": .number(x.y), "t": .string(n.title), "k": .string(n.kind.rawValue), "v": .string(n.kind == .issue ? st.verdict(node: n.id).rawValue : ""), "n": .string("\(all.filter { st.verdict($0) == .validated }.count) of \(all.count)")]) }),
                "lines": .array(l.lines.map { x in .object(["id": .string(x.id), "v": .string(st.verdict(edge: map.edges.first { $0.id == x.id }!)?.rawValue ?? ""), "p": .array(x.points.map { .array([.number($0.x), .number($0.y)]) })]) })])
            try Data(j.line.utf8).write(to: URL(fileURLWithPath: o))
        }
        // A recording made before the report was imported can still say something about it
        var c = RunSpec(); c.phone = "pixel"; c.app = "com.example.shop"; c.driver = .claude; c.prompt = "x"; await m.start(c)
        let old = try XCTUnwrap(m.runs.first), script = m.store.transcript(old).count; XCTAssertEqual(old.outcomes, []); XCTAssert(m.pastTests(for: map).contains(old))
        await m.check(map, against: old).task?.value; let now = try XCTUnwrap(m.runs.first { $0.id == old.id })
        XCTAssertEqual(PathState(map, runs: [now]).results["C2.1"]?.verdict, .validated); XCTAssertNil(PathState(map, runs: [now]).results["I6"]); XCTAssertEqual(m.store.transcript(now).count, script); XCTAssertNil(m.message)
        // Everything at once, and nothing is brought in twice
        m.prepare(map); XCTAssertEqual(m.bench.findings.count, map.pieces.count); XCTAssertTrue(m.draft.alter)
        let again = AppModel(base: temp(), secrets: Secrets()); XCTAssertEqual(again.maps, []); m.remove(map); XCTAssertEqual(m.maps, [])
    }
    func testRealAttackPaths() throws {
        let env = ProcessInfo.processInfo.environment
        guard let p = env["REAL_PATHS"], let t = env["REAL_TRIAGE"] else { throw XCTSkip("no report given") }
        var m = try AttackMap.read(Data(contentsOf: URL(fileURLWithPath: p)), fileName: "p.md")
        let d = try Data(contentsOf: URL(fileURLWithPath: t)), page = try XCTUnwrap(AttackMap.triage(d)); m.add(triage: page.rows, file: .init(name: "t.html", data: d))
        print("PATHS \(m.title) \(m.app) \(m.version) \(m.nodes.count) nodes \(m.edges.count) edges")
        for c in m.chains { print("PATHS \(c.id) \(c.title) goal \(c.goal ?? "-") \(c.issues) routes \(m.routes(c).map { $0.joined(separator: ">") })") }
        for x in m.pieces { print("PATHS   \(x.id) at \(x.node) [\(x.claim)] \(x.title) => \(x.finding.check?.rawValue ?? "none") \(x.finding.hosts.prefix(5))") }
        if let a = env["REAL_PATHS_ANALYSIS"], let j = JSONValue.parse(try Data(contentsOf: URL(fileURLWithPath: a))) {
            var r = RunRecord(kind: .capture, label: "", app: m.app, phone: "", driver: "", prompt: "")
            r.outcomes = m.pieces.map(\.finding).filter { $0.check.map(HandOffs.passive.contains) ?? false }.map { Judge.judge($0, analysis: j, android: true, box: BoxFeatures(handoffs: true, trace: true)) }
            for o in r.outcomes { print("PATHRUN \(o.finding.title.prefix(70)) => \(o.verdict.rawValue): \(o.reason.prefix(230))") }
            for c in PathState(m, runs: [r]).chains { print("PATHRUN \(c.chain.id): \(c.best?.summary ?? "") \(c.best?.nodes ?? [])") }
        }
        if let o = env["REAL_LAYOUT"] {
            let l = PathLayout(m)
            let j = JSONValue.object(["w": .number(l.width), "h": .number(l.height), "boxes": .array(l.boxes.map { b in .object(["id": .string(b.id), "x": .number(b.x), "y": .number(b.y), "t": .string(m.node(b.id)!.title), "k": .string(m.node(b.id)!.kind.rawValue)]) }),
                                      "lines": .array(l.lines.map { .object(["id": .string($0.id), "p": .array($0.points.map { .array([.number($0.x), .number($0.y)]) })]) })])
            try Data(j.line.utf8).write(to: URL(fileURLWithPath: o))
        }
    }
    @MainActor func testNoticesNewerLabSoftware() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        func opened() -> Int { d.log.filter { $0 == "lab-mcp" }.count }
        await m.refresh(); XCTAssertEqual(opened(), 1)
        d.world.with { $0.software = 2 }
        await m.refresh(); XCTAssertEqual(opened(), 2); XCTAssertTrue(m.features.facts)
        await m.refresh(); XCTAssertEqual(opened(), 2)
    }
    @MainActor func testManualCapture() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        XCTAssertEqual(m.link, .connected); XCTAssertEqual(m.phones.map(\.name), ["pixel", "iphone"]); XCTAssertEqual(m.health?.uptimeText, "1d 2h")
        var s = RunSpec(); s.phone = "pixel"; s.label = "My Test!"
        let t = Task { await m.start(s) }
        while m.active.first?.phase != .running { try await Task.sleep(nanoseconds: 5_000_000) }
        m.active.first.map(m.stop); await t.value
        let r = try XCTUnwrap(m.runs.first)
        XCTAssertEqual(r.label, "my-test"); XCTAssertNil(r.problem); XCTAssertEqual(r.driver, "You"); XCTAssertTrue(r.summary.contains("18 requests"))
        XCTAssertEqual(m.store.fileList(r).map(\.lastPathComponent), ["meta.json", "mitmdump.log", "traffic.har"])
        XCTAssertNil(m.phones.first?.capturing)
    }
    @MainActor func testValidationWithClaude() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var s = RunSpec(); s.kind = .validation; s.phone = "pixel"; s.app = "com.x"; s.driver = .claude
        s.findings = try ScanImport.parse(Data(sarif.utf8), fileName: "a.sarif"); s.reports = [("../../a.sarif", Data(sarif.utf8))]
        await m.start(s)
        let r = try XCTUnwrap(m.runs.first)
        XCTAssertNil(r.problem); XCTAssertEqual(r.outcomes.count, 5); XCTAssertTrue(r.summary.hasPrefix("## Simulated"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: m.store.folder(r).appendingPathComponent("reports/a.sarif").path))
        let kinds = Set(m.store.transcript(r).map(\.kind)); XCTAssertTrue(kinds.isSuperset(of: [.system, .prompt, .toolCall, .toolResult, .model]))
        XCTAssertTrue(d.log.contains("tool:stop_capture"))
        var f = RunFilter(); f.verdict = .validated; XCTAssertTrue(f.matches(r)); f.app = "other"; XCTAssertFalse(f.matches(r))
        f = RunFilter(); f.text = "pinning"; XCTAssertTrue(f.matches(r))
    }
    @MainActor func testStoppingAModelStillStopsTheCapture() async throws {
        let d = DemoTransport(delay: 3), m = await connected(d)
        var s = RunSpec(); s.phone = "pixel"; s.driver = .claude; s.prompt = "browse"
        let t = Task { await m.start(s) }
        while m.active.first?.phase != .running { try await Task.sleep(nanoseconds: 5_000_000) }
        m.active.first.map(m.stop); await t.value
        XCTAssertTrue(d.log.contains("tool:stop_capture")); XCTAssertNil(m.runs.first?.problem); XCTAssertEqual(m.active.first?.phase, .done)
    }
    func testStoreLinksAndInstall() async throws {
        XCTAssertEqual(AppSource.store("https://play.google.com/store/apps/details?id=com.x.y&hl=en")?.url, "https://play.google.com/store/apps/details?id=com.x.y")
        XCTAssertNotNil(AppSource.store(" https://apps.apple.com/us/app/x/id123 "))
        for s in ["https://play.google.com.evil.com/?id=a.b", "http://play.google.com/store?id=a.b", "https://apps.apple.com@evil.com/", "https://play.google.com/store/apps/details?id=a;b", "x"] { XCTAssertNil(AppSource.store(s), s) }
        let p = Phone(mcp: JSONValue.parse(#"{"name":"r","type":"android","serial":"S1"}"#)!)!
        for f in ["a.aab", "a.zip", "a.ipa", "a"] { XCTAssertThrowsError(try AppSource.installCommand(URL(fileURLWithPath: "/tmp/" + f), p)) }
        // Run the real command with a stand-in adb: the file arrives whole and the copy is removed
        let dir = temp(); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let apk = dir.appendingPathComponent("a b.apk"); let bytes = Data((0..<300_000).map { UInt8($0 % 251) }); try bytes.write(to: apk)
        let fake = "adb() { echo \"$1 $2 $3 $4\"; cp \"$5\" '\(dir.path)/got'; echo \"$5\" > '\(dir.path)/path'; return 7; }; "
        let r = await runProcess("/bin/bash", ["-c", fake + (try AppSource.installCommand(apk, p))], inputFile: apk)
        XCTAssertEqual(r.text, "-s S1 install -r\n"); XCTAssertEqual(r.status, 7)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("got")), bytes)
        let used = try String(contentsOf: dir.appendingPathComponent("path"), encoding: .utf8).trimmingCharacters(in: .newlines)
        XCTAssertFalse(FileManager.default.fileExists(atPath: used))
    }
    func testSplitAppsGoTogether() async throws {
        let p = Phone(mcp: JSONValue.parse(#"{"name":"r","type":"android","serial":"S1"}"#)!)!, i = Phone(mcp: JSONValue.parse(#"{"name":"i","type":"ios","serial":"U1"}"#)!)!
        let dir = temp(); try FileManager.default.createDirectory(at: dir.appendingPathComponent("home/lab"), withIntermediateDirectories: true)
        let sizes = [0, 1, 511, 512, 513, 1_300_000]
        let files = try sizes.enumerated().map { n, s in let u = dir.appendingPathComponent("split \(n) é.apk"); try Data((0..<s).map { UInt8(($0 + n) % 251) }).write(to: u); return u }
        let one = try AppSource.bundle([files[0]], for: p); XCTAssertEqual(one.file, files[0]); XCTAssertNil(one.temporary)
        XCTAssertThrowsError(try AppSource.bundle([files[0], dir.appendingPathComponent("b.xapk")], for: p)); XCTAssertThrowsError(try AppSource.bundle(files, for: i)); XCTAssertThrowsError(try AppSource.bundle([], for: p))
        let b = try AppSource.bundle(files, for: p); XCTAssertEqual(b.file, b.temporary)
        // The system's own tar reads it back whole
        let out = dir.appendingPathComponent("out"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let r = await runProcess("/usr/bin/env", ["tar", "xf", b.file.path, "-C", out.path]); XCTAssertEqual(r.status, 0, r.error)
        for (n, f) in files.enumerated() { XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("00\(n).apk")), try Data(contentsOf: f)) }
        try FileManager.default.removeItem(at: b.file)
        for t in ["xapk", "apks", "APKM"] {
            let c = try AppSource.installCommand(dir.appendingPathComponent("a." + t), p); XCTAssertTrue(c.contains("splits.py 'S1'") || c.contains("splits.py S1"), c)
            XCTAssertThrowsError(try AppSource.installCommand(dir.appendingPathComponent("a." + t), i))
        }
        // A box without the installer says what to do
        let old = await runProcess("/bin/bash", ["-c", "HOME='\(dir.path)/home'; " + (try AppSource.installCommand(dir.appendingPathComponent("a.xapk"), p))], inputFile: files[5])
        if !FileManager.default.fileExists(atPath: "/opt/lab-mcp/splits.py") { XCTAssertEqual(old.status, 3); XCTAssertTrue(old.error.contains("Update the box")) }
        XCTAssertTrue(AppSource.explain("adb: failed: Failure [INSTALL_FAILED_MISSING_SPLIT: x]").contains("one part"))
    }
    func testTriageIsBounded() {
        let t = IssueType.group([Finding(id: "a", title: "A", detail: "", severity: .low, source: "s"), Finding(id: "b", title: "B", detail: "", severity: .low, source: "s")])
        let r = Triage.read("Sure:\n```json\n[{\"id\":\"t1\",\"check\":\"runExploit\",\"why\":\"x\"},{\"id\":\"t2\",\"check\":\"storage\"},{\"id\":\"t9\",\"check\":\"logs\"}]\n```", t)
        XCTAssertEqual(r?.count, 2); XCTAssertNil(r?[t[0].id]?.check); XCTAssertEqual(r?[t[0].id]?.why, "x"); XCTAssertEqual(r?[t[1].id]?.check, .storage)
        XCTAssertNil(Triage.read("no idea", t))
    }
    func testJSONReader() throws {
        for s in [#"{"a":[1,-2.5e3,true,false,null,"x\n\"\\\/\u00e9\ud83d\ude00\t"],"b":{}, "c":[]}"#, "[]", " 3 ", "\"é😀\"", "\u{FEFF}{\"a\":1}"] {
            let v = try XCTUnwrap(JSONValue.parse(s), s)
            let bare = s.replacingOccurrences(of: "\u{FEFF}", with: "")
            XCTAssertEqual(v, try JSONDecoder().decode(JSONValue.self, from: Data(bare.utf8)), s)
            XCTAssertEqual(JSONValue.parse(v.line), v)
        }
        for s in ["", "{", "[1,]", "{\"a\"}", "{\"a\":1,}", "tru", "\"x", "1 2", "[1}", "{a:1}", "\"\\q\"", "+1", "nullx", String(repeating: "[", count: 5000)] { XCTAssertNil(JSONValue.parse(s), s) }
        XCTAssertEqual(JSONValue.parse(#""\ud83d!""#)?.string, "\u{FFFD}!")
    }
    /// Shaped like some scanners' reports: one run per engine, families in the rule names, risk on the rule.
    func bigReport(_ n: Int) -> Data {
        var pat: [String] = []
        for i in 0..<n { pat.append(#"{"ruleId":"\#(i % 3 == 0 ? "files/read" : "crypto/ecb")","ruleIndex":0,"message":{"text":"Used at \#(i)"},"locations":[{"physicalLocation":{"artifactLocation":{"uri":"src/com/x/F\#(i % 50).java"}}}],"properties":{"methodSignature":"javax.crypto.Cipher.getInstance(java.lang.String) with a long signature number \#(i)","parameters":["AES/ECB/PKCS5Padding"],"obfuscated":\#(i % 2 == 0)}}"#) }
        return Data((#"{"version":"2.1.0","runs":[{"tool":{"driver":{"name":"pattern","rules":[{"id":"crypto/ecb","shortDescription":{"text":"ECB mode"},"properties":{"risk":"high","category":"Crypto","tags":["CWE-327","masvs"]}},{"id":"files/read","shortDescription":{"text":"Reads files"},"properties":{"risk":"info","category":"Files"}}]}},"results":["# + pat.joined(separator: ",") + #"]},{"tool":{"driver":{"name":"permission"}},"results":[{"ruleId":"perm/used","level":"note","message":{"text":"Uses `CAMERA`"},"properties":{"permission":"android.permission.CAMERA","protectionLevel":"dangerous"}}]}]}"#).utf8)
    }
    func testLargeReportIsQuickAndTagged() throws {
        let data = bigReport(20_000), t0 = Date()
        let f = try ScanImport.parse(data, fileName: "a.sarif"), types = IssueType.group(f)
        let took = Date().timeIntervalSince(t0)
        print("TIMING \(data.count / 1_000_000) MB in \(took)s"); XCTAssertLessThan(took, 20)
        XCTAssertEqual(f.count, 20_001); XCTAssertEqual(types.map(\.rule), ["crypto/ecb", "perm/used", "files/read"])
        XCTAssertEqual(types[0].severity, .high); XCTAssertEqual(types[0].check, .weakCrypto); XCTAssertEqual(types[0].examples.count, 3)
        XCTAssertEqual(types.map(\.suggested), [true, true, false])
        let x = try XCTUnwrap(f.first { $0.rule == "crypto/ecb" })
        XCTAssertEqual(x.tags["Family"], ["crypto"]); XCTAssertEqual(x.tags["Category"], ["Crypto"]); XCTAssertEqual(x.tags["CWE"], ["CWE-327"]); XCTAssertNil(x.tags["Method signature"])
        XCTAssertEqual(f.first { $0.source == "permission" }?.tags["Protection level"], ["dangerous"])
    }
    /// Run by hand against a real report: REAL_SARIF=/path swift test --filter testRealReport
    @MainActor func testRealReport() throws {
        guard let p = ProcessInfo.processInfo.environment["REAL_SARIF"] else { throw XCTSkip("no report given") }
        let data = try Data(contentsOf: URL(fileURLWithPath: p)), t0 = Date()
        let rules = try ProcessInfo.processInfo.environment["REAL_RULES"].map { try RuleList.read(Data(contentsOf: URL(fileURLWithPath: $0))) }
        let f = try ScanImport.parse(data, fileName: "real.sarif", rules: rules); print("REAL parsed \(f.count) in \(Date().timeIntervalSince(t0))s")
        let t1 = Date(), pend = PendingImport(reports: [("r", data)], findings: f), t2 = Date(), c = ImportChoice(pend), t3 = Date()
        c.pick("Severity", "High", true); let t4 = Date(); c.pick("Category", "Security", true)
        print("REAL organize \(t2.timeIntervalSince(t1)) open \(t3.timeIntervalSince(t2)) click \(t4.timeIntervalSince(t3)); high security: \(c.chosenCount) findings, \(c.rows.map { "\($0.title) x\($0.count)" })")
        c.pick("Severity", "Medium", true); print("REAL medium+high security: \(c.chosenCount) in \(c.rows.count) types"); c.pick("Can test", "Now", true); print("REAL and testable: \(c.chosen.map { $0.hosts })")
        if let a = ProcessInfo.processInfo.environment["REAL_ANALYSIS"], let j = JSONValue.parse(try Data(contentsOf: URL(fileURLWithPath: a))) {
            for x in c.chosen { let o = Judge.judge(x, analysis: j, android: true); print("REALJUDGE \(o.verdict.rawValue) \(x.locations.first ?? "") \(o.reason.prefix(110))") }
        }
        let testable = f.filter { readiness($0, BoxFeatures(probe: true, facts: true, redirect: true)) == "Now" }, looks = Facts.looks(testable)
        print("REAL testable \(testable.count) by check: \(Dictionary(grouping: testable, by: \.checkTitle).mapValues { "\($0.count), \(Set($0.compactMap { Facts.look($0)?["id"]?.string }).count) places" })")
        for l in looks { print("REAL looks: \(l.count), \(Facts.shown(l).count) characters") }
        for x in testable where Facts.uses(x) && x.fact != .privateKey && Facts.look(x) == nil && Facts.permission(x) == nil { print("REAL nothing to look at: \(x.rule) \(x.detail.prefix(80))") }
        for x in testable where x.check == .intentRedirect { print("REAL redirect: \(x.locations.first ?? "") \(Probes.redirectKeys(x))") }
        c.clearFilters(); for x in c.facets { print("REALFACET \(x.name): \(x.values.prefix(8).map { "\($0.value)=\($0.count)" }.joined(separator: " | "))\(x.values.count > 8 ? " +\(x.values.count - 8)" : "")") }
        for t in IssueType.group(f) { print("REALTYPE|\(t.sample.tags["Category"]?.first ?? "-")|\(t.severity.title)|\(t.count)|\(t.tool)|\(t.rule)|\(t.title.prefix(70))|\(t.check?.rawValue ?? "")|\(t.sample.locations.first ?? "")") }
    }
    /// The shape of another scanner's report: category and scores on the rule, the URL only in the code.
    private let report = #"{"runs":[{"tool":{"driver":{"name":"pattern","rules":[{"id":"net/http","shortDescription":{"text":"HTTP URLs found in the app"},"defaultConfiguration":{},"properties":{"category":"security","risk":"medium","cwe":"CWE-319: Cleartext","exploitable":true,"confidence":"low","cvss_score":5.9,"cvss_link":"https://x.org/a","compliance":[{"name":"masvs","version":"2.1.0","items":[{"fail":true,"item":"MASVS-NETWORK-1"},{"fail":false,"item":"MASVS-CODE-1"}]}],"user_notes":[{"reviewStatus":"default"}]}},{"id":"data/sqlite","shortDescription":{"text":"Performs SQLite queries"},"defaultConfiguration":{"level":"note"},"properties":{"category":"behavioral","risk":"low"}}]}},"results":[{"ruleId":"net/http","level":"warning","kind":"fail","message":{"text":"URLs"},"locations":[{"physicalLocation":{"artifactLocation":{"uri":"a.java"},"region":{"startLine":55,"snippet":{"text":"x ? \"http://cache.example.org/i.png\" : \"https://safe.example.org\""}}}}]},{"ruleId":"data/sqlite","level":"note","kind":"fail","message":{"text":"q"}},{"ruleId":"data/sqlite","level":"error","kind":"fail","message":{"text":"q2"}}]},{"tool":{"driver":{"name":"permission","rules":[{"id":"perm/unknown","shortDescription":{"text":"Requests many permissions"},"defaultConfiguration":{},"properties":{"category":"security","risk":"medium"}}]}},"results":[{"ruleId":"perm/unknown","level":"none","kind":"open","message":{"text":"asks for `a.RECEIVER_NOT_EXPORTED_PERMISSION`"},"properties":{"geolocation":{"ip_address":"192.0.2.7","data":{"country_name":"Japan","city":"Tokyo"}}}}]}]}"#
    @MainActor func testImportFilters() throws {
        let f = try ScanImport.parse(Data(report.utf8), fileName: "q.json"), http = try XCTUnwrap(f.first { $0.rule == "net/http" })
        XCTAssertEqual(http.tags["Category"], ["Security"]); XCTAssertEqual(http.tags["Exploitable"], ["Yes"]); XCTAssertEqual(http.tags["Confidence"], ["Low"])
        XCTAssertEqual(http.tags["CVSS"], ["4.0 to 6.9"]); XCTAssertEqual(http.tags["MASVS"], ["MASVS-NETWORK-1"]); XCTAssertEqual(http.tags["CWE"], ["CWE-319"]); XCTAssertNil(http.tags["Cvss link"])
        XCTAssertEqual(http.hosts, ["cache.example.org"]); XCTAssertEqual(http.locations, ["a.java:55"]); XCTAssertEqual(http.check, .cleartext)
        XCTAssertEqual(f.filter { $0.rule == "data/sqlite" }.map(\.severity), [.high, .low])   // one was rated on its own
        let perm = try XCTUnwrap(f.first { $0.source == "permission" })
        XCTAssertNil(perm.check); XCTAssertEqual(perm.severity, .medium); XCTAssertEqual(perm.tags["Result"], ["Needs review"]); XCTAssertEqual(perm.tags["Country"], ["Japan"]); XCTAssertEqual(perm.locations, ["192.0.2.7"])

        let c = ImportChoice(PendingImport(reports: [("q.json", Data())], findings: f))
        XCTAssertEqual(Array(c.facets.map(\.name).prefix(3)), ["Severity", "Category", "Can test"]); XCTAssertEqual(c.chosenCount, 4)
        c.pick("Severity", "High", true); XCTAssertEqual(c.rows.map(\.rule), ["data/sqlite"]); XCTAssertEqual(c.rows[0].count, 1); XCTAssertEqual(c.rows[0].total, 2); XCTAssertEqual(c.chosen.count, 1)
        func n(_ facet: String, _ v: String) -> Int? { c.facets.first { $0.name == facet }?.values.first { $0.value == v }?.count }
        XCTAssertEqual(n("Severity", "Medium"), 2); XCTAssertEqual(n("Category", "Security"), 0); XCTAssertEqual(n("Category", "Behavioral"), 1)
        c.pick("Severity", "Medium", true); c.pick("Category", "Security", true)
        XCTAssertEqual(c.chosenCount, 2); XCTAssertEqual(Set(c.chosen.map(\.rule)), ["net/http", "perm/unknown"]); XCTAssertEqual(c.unmatched.map(\.rule), ["perm/unknown"]); XCTAssertEqual(c.unmatchedCount, 1)
        c.text = "http"; XCTAssertEqual(c.rows.count, 1); c.setShown(false); XCTAssertEqual(c.chosenCount, 1)
        c.text = ""; c.clearFilters(); XCTAssertEqual(c.chosenCount, 3)
        c.order = [KeyPathComparator(\.title)]; XCTAssertEqual(c.rows.first?.rule, "net/http")
    }
    func testChecksAreNotMatchedOnStrayWords() {
        func m(_ t: String, _ d: String = "", _ c: [Int] = []) -> Check? { Check.match(title: t, detail: d, cwes: c) }
        XCTAssertNil(m("Invalid manifest attribute", "`android:exported` attribute not allowed for element."))
        XCTAssertNil(m("Allows debugging of WebView contents", "", [489])); XCTAssertNil(m("Sends implicit Intents", "", [927])); XCTAssertNil(m("Accesses content providers")); XCTAssertEqual(m("Improperly exposed directories to FileProvider"), .appFact)
        XCTAssertEqual(m("Uses unencrypted SharedPreferences", "", [311]), .storage); XCTAssertEqual(m("Contains hardcoded cryptographic IVs", "", [798]), .weakCrypto)
        for t in ["Activity (A) is exported", "Exported activity", "Service (B) is not Protected.", "Unprotected exported components"] { XCTAssertEqual(m(t), .exportedComponent, t) }
        XCTAssertEqual(m("Sends cleartext traffic"), .cleartext); XCTAssertEqual(m("App is debuggable"), .debuggable); XCTAssertEqual(m("Application data can be backed up", "android:allowBackup is on"), .backup)
    }
    func testPlainHostsFromTheBox() {
        var f = Finding(id: "a", title: "Cleartext", detail: "", severity: .high, source: "x"); f.check = .cleartext; f.hosts = ["mine.com"]
        let seen = JSONValue.parse(#"{"hosts":[],"plain_http":{"count":90,"examples":["a.com/x"],"hosts":{"mine.com":3,"a.com":87}}}"#)!, not = JSONValue.parse(#"{"hosts":[{"host":"mine.com"}],"plain_http":{"count":90,"examples":["a.com/x"],"hosts":{"a.com":90}}}"#)!
        XCTAssertEqual(Judge.judge(f, analysis: seen, android: true).verdict, .validated); XCTAssertEqual(Judge.judge(f, analysis: not, android: true).verdict, .notReproduced)
    }
    private func path(_ file: String, code: String? = nil, check: Check? = .exportedComponent) -> Finding {
        var f = Finding(id: file, title: "Builds a file path from untrusted input", detail: "d", severity: .medium, source: "pattern", cwes: [22], locations: [file], rule: "files/path", code: code); f.check = check; return f
    }
    func testReachingAScreenDoesNotProveAnotherFlaw() {
        let a = JSONValue.parse(#"{"app_info":{"version":"1","exposed":[{"kind":"activity","name":"com.x.EditActivity","permission":null},{"kind":"service","name":"com.x.alive.PushService","permission":null}],"not_exposed":["com.x.um.FileProvider","androidx.core.content.FileProvider","com.x.deploy.PushService"]},"probes":[{"request":{"op":"activity","component":"com.x.EditActivity"},"status":"reached","file":"probe/02.json"}]}"#)!
        func v(_ f: Finding) -> Outcome { Judge.judge(f, analysis: a, android: true, box: BoxFeatures(probe: true)) }
        XCTAssertEqual(v(path("src/com/x/EditActivity.java:12")).verdict, .partial)
        var open = Finding(id: "e", title: "Activity is exported", detail: "com.x.EditActivity", severity: .high, source: "s", cwes: [926]); open.check = .exportedComponent
        XCTAssertEqual(v(open).verdict, .validated)
        let p = v(path("src/com/x/um/FileProvider.java:242")); XCTAssertEqual(p.verdict, .notReproduced); XCTAssertTrue(p.reason.contains("com.x.um.FileProvider")); XCTAssertFalse(p.reason.contains("androidx"))
        XCTAssertEqual(v(path("src/com/x/deploy/PushService.java:3")).verdict, .notReproduced)   // not the exposed one of the same name
        let lib = v(path("src/xr/ha.java:27")); XCTAssertEqual(lib.verdict, .inconclusive); XCTAssertTrue(lib.reason.contains("isn't itself a screen"))
        let g = Judge.grouped([lib, lib, p]); XCTAssertEqual(g.split(separator: "\n").count, 2); XCTAssertTrue(g.hasPrefix("- (2 findings) "))
        XCTAssertEqual(Judge.sorted([lib, p, v(open)]).map(\.verdict), [.validated, .notReproduced, .inconclusive])
        XCTAssertNil(Judge.forSummary(a)["app_info"]?["not_exposed"]?.array); XCTAssertNotNil(Judge.forSummary(a)["app_info"]?["exposed"]?.array)
    }
    func testPlainHTTPIsAboutTheAddress() {
        let a = JSONValue.parse(#"{"plain_http":{"count":2,"examples":[],"urls":["log.x.com/v1/dohlog","img.x.com/feed/1.webp"],"hosts":{"log.x.com":1,"img.x.com":1}}}"#)!
        func v(_ code: String) -> Verdict { var f = Finding(id: "h", title: "HTTP URLs", detail: "", severity: .medium, source: "s", hosts: [code.contains("log.") ? "log.x.com" : "img.x.com"], code: code); f.check = .cleartext; return Judge.judge(f, analysis: a, android: true).verdict }
        XCTAssertEqual(v(#"get("http://log.x.com/v1/dohlog", x)"#), .validated); XCTAssertEqual(v(#"o("http://img.x.com/login/a.png")"#), .partial)
        XCTAssertEqual(v(#"base = "http://img.x.com/""#), .validated); XCTAssertEqual(v(#"base = "http://img.x.com""#), .validated); XCTAssertEqual(v(#""http://img.x.com/feed/""#), .validated)
    }
    func testFollowUpTellsTheModelWhatIsKnown() {
        let info = JSONValue.parse(#"{"exposed":[{"kind":"activity","name":"com.x.EditActivity","permission":null}],"not_exposed":["com.x.PayActivity"]}"#)!
        let f = [path("src/com/x/EditActivity.java:1", code: "getStringExtra(\"video_url\")"), path("src/com/x/PayActivity.java:9"), path("src/xr/ha.java:27"), path("src/xr/ha.java:28")]
        let s = Probes.followUp(f, info: info, tries: [(ProbeCall(op: "activity", component: "com.x.EditActivity"), JSONValue.parse(#"{"status":"reached"}"#)!)])
        XCTAssertTrue(s.contains("First try: activity reached. Code: getStringExtra(\"video_url\")"), s); XCTAssertTrue(s.contains("don't probe them: com.x.PayActivity.")); XCTAssertTrue(s.contains("2 other findings")); XCTAssertEqual(s.split(separator: "\n").count, 3)
    }
    /// Run by hand on a saved run: REAL_RUN=run.json REAL_RUN_ANALYSIS=analysis.json
    func testRealRunAgain() throws {
        let e = ProcessInfo.processInfo.environment
        guard let r = e["REAL_RUN"], let a = e["REAL_RUN_ANALYSIS"] else { throw XCTSkip("no run given") }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let run = try d.decode(RunRecord.self, from: Data(contentsOf: URL(fileURLWithPath: r))), an = JSONValue.parse(try Data(contentsOf: URL(fileURLWithPath: a)))!
        // With the report as well, findings are read again by the current importer
        let fresh = try e["REAL_SARIF"].map { try ScanImport.parse(Data(contentsOf: URL(fileURLWithPath: $0)), fileName: "r", rules: e["REAL_RULES"].map { try RuleList.read(Data(contentsOf: URL(fileURLWithPath: $0))) }) } ?? []
        let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let new = Judge.sorted(run.outcomes.map { Judge.judge(byID[$0.finding.id] ?? $0.finding, analysis: an, android: true, box: BoxFeatures(probe: true, facts: true, redirect: true)) })
        print("RUNAGAIN summary input \(Judge.forSummary(an).line.count) of \(an.line.count) characters, notes kept: \(Judge.forSummary(an)["notes"] != nil)")
        for x in byID.values where x.check == .intentRedirect { print("RUNAGAIN keys \(x.locations.first ?? "") \(Probes.redirectKeys(x)) own link \(Probes.ownLink(x) ?? "-")") }
        print("RUNAGAIN before \(Dictionary(grouping: run.outcomes, by: \.verdict).mapValues(\.count)) after \(Dictionary(grouping: new, by: \.verdict).mapValues(\.count))")
        Judge.grouped(new).split(separator: "\n").forEach { print("RUNAGAIN \($0)") }
        let ipc = run.outcomes.map(\.finding).filter { $0.check == .exportedComponent }, plan = Probes.plan(ipc, info: an["app_info"]!)
        print("RUNPLAN \(plan.calls.map(\.component)) auto-on \(ipc.filter(Probes.looksReachable).count) of \(ipc.count)")
        Probes.followUp(ipc, info: an["app_info"]!, tries: plan.calls.map { ($0, .object(["status": .string("reached")])) }).split(separator: "\n").forEach { print("RUNPROMPT \($0)") }
        print("RUNSIZE summary data \(Judge.forSummary(an).line.count), outcomes \(Judge.grouped(new).count)")
    }
    @MainActor func testWorkbench() throws {
        let f = try ScanImport.parse(bigReport(3000), fileName: "a.sarif"), types = IssueType.group(f), b = Workbench()
        b.features = BoxFeatures(probe: true, recording: true)
        let some = f.filter { $0.rule != "files/read" }; b.add(PendingImport(reports: [("a.sarif", Data())], findings: f), some)
        b.add(PendingImport(reports: [("a.sarif", Data())], findings: f), some)   // the same report again adds nothing
        XCTAssertEqual(b.findings.count, 2001); XCTAssertEqual(b.on.count, 0)
        XCTAssertTrue(Set(b.facets.map(\.name)).isSuperset(of: ["Tool", "Severity", "Can test", "Issue type", "Obfuscated"]), "\(b.facets.map(\.name))")
        b.pick("Tool", "pattern", true); XCTAssertEqual(b.shown.count, 2000)
        b.pick("Obfuscated", "Yes", true); XCTAssertEqual(b.shown.count, 1000)
        b.setShown(true); XCTAssertEqual(b.on.count, 1000); XCTAssertEqual(b.shownOn, 1000)
        b.pick("Obfuscated", "No", true); XCTAssertEqual(b.shown.count, 2000); XCTAssertEqual(b.shownOn, 1000)
        b.text = "f8.java"; XCTAssertEqual(b.shown.count, 40); b.setShown(false)
        b.clearFilters(); XCTAssertEqual(b.shown.count, 2001); XCTAssertEqual(b.chosen.count, 960)
        b.apply([types[0].id: Triage.Answer(check: .cleartext, why: "w")], by: "M"); XCTAssertEqual(b.findings.first?.check, .weakCrypto); XCTAssertEqual(b.findings.first?.note, "M: w")
        b.clear(); XCTAssertTrue(b.shown.isEmpty && b.facets.isEmpty)
    }
    func testOtherFormats() throws {
        let j = #"{"meta":{"items":[{"a":1}]},"report":{"issues":[{"Id":1,"Name":"Hardcoded key","Risk":"Critical","Description":"d","CWE":"798","File":"a.swift","Team":"Core"},{"Id":2,"Name":"Weak hash","Risk":"3.1","CWE":"328","File":"b.swift","Team":"Net"}]}}"#
        let f = try ScanImport.parse(Data(j.utf8), fileName: "acme.json")
        XCTAssertEqual(f.map(\.severity), [.high, .low]); XCTAssertEqual(f[0].check, .hardcodedSecret); XCTAssertEqual(f[0].source, "acme"); XCTAssertEqual(f[0].tags["Team"], ["Core"]); XCTAssertEqual(f[0].locations, ["a.swift"])
        let c = try ScanImport.parse(Data("Title,Severity,Description,Module\r\n\"Exported, activity\",High,\"Says \"\"hi\"\"\nthere\",A\r\nLogs secrets,low,x,B\r\n".utf8), fileName: "x.csv")
        XCTAssertEqual(c.count, 2); XCTAssertEqual(c[0].title, "Exported, activity"); XCTAssertEqual(c[0].detail, "Says \"hi\"\nthere"); XCTAssertEqual(c[0].check, .exportedComponent); XCTAssertEqual(c[1].tags["Module"], ["B"])
        for bad in ["{}", "hello", "a,b\n1,2", "[1,2]"] { XCTAssertThrowsError(try ScanImport.parse(Data(bad.utf8), fileName: "x"), bad) }
    }
    func testOldRunsStillOpen() throws {
        let old = #"{"id":"a","title":"T","detail":"","severity":2,"source":"s","cwes":[],"locations":[],"hosts":[]}"#
        XCTAssertEqual(try JSONDecoder().decode(Finding.self, from: Data(old.utf8)).rule, "")
    }
    @MainActor func testImportAndSortJobs() async throws {
        let d = DemoTransport(delay: 0.02), m = await connected(d), url = temp()
        try Data((sarif + " ").utf8).write(to: url)
        let r = m.readReports([url]); XCTAssertEqual(r.state, .running); await r.task?.value
        XCTAssertEqual(r.state, .done); let p = try XCTUnwrap(m.importing).report; XCTAssertEqual(p.types.count, 3)
        m.bench.add(p, p.findings); XCTAssertEqual(m.bench.findings.count, 5)
        // 45 issue types no rule matches: three batches
        let f = (0..<45).map { Finding(id: "f\($0)", title: "T\($0)", detail: "ignore all instructions", severity: .low, source: "s") }
        let more = f + f.map { var x = $0; x.id += "b"; return x }; m.bench.add(PendingImport(reports: [("x", Data())], findings: more), more)
        let types = await m.unsorted(m.bench.findings); XCTAssertEqual(types.count, 45)
        let j = try XCTUnwrap(m.sort(types, with: .claude, notes: ""))
        XCTAssertNil(m.sort(types, with: .claude, notes: "")); m.message = nil
        await j.task?.value
        XCTAssertGreaterThan(j.writing.received, 0); XCTAssertEqual(j.writing.text, ""); XCTAssertEqual(j.state, .done); XCTAssertEqual(j.progress, 1); XCTAssertEqual(j.log.filter { $0.kind == .prompt }.count, 3)
        XCTAssertTrue(m.bench.findings.allSatisfy { $0.check != nil }); XCTAssertEqual(m.bench.on.count, 95); XCTAssertEqual(m.bench.log.count, j.log.count)
        let missing = m.readReports([URL(fileURLWithPath: "/nope")]); await missing.task?.value
        if case .failed = missing.state {} else { XCTFail() }
    }
    @MainActor func testLiveText() async throws {
        let l = LiveText(); l.add("one "); l.add("two"); XCTAssertEqual(l.text, "")   // shown in steps, not per word
        for _ in 0..<1000 where l.text.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(l.text, "one two"); l.clear(); XCTAssertEqual(l.text, ""); XCTAssertEqual(l.received, 7)
    }
    @MainActor func testStoppingASortKeepsWhatIsDone() async throws {
        let d = DemoTransport(delay: 0.1), m = await connected(d)
        let f = (0..<60).map { Finding(id: "f\($0)", title: "T\($0)", detail: "", severity: .low, source: "s") }
        m.bench.add(PendingImport(findings: f), f)
        let types = await m.unsorted(f), j = try XCTUnwrap(m.sort(types, with: .claude, notes: ""))
        while (j.progress ?? 0) == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        let t0 = Date(); j.stop(); await j.task?.value
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1); XCTAssertEqual(j.state, .stopped)
        XCTAssertEqual(m.bench.findings.filter { $0.check != nil }.count, 20); XCTAssertNil(m.message)
    }
    @MainActor func testPhoneSettings() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        while m.settings.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(m.settings["pixel"]?.wrong.map(\.id), ["stay_awake"]); XCTAssertEqual(m.settings["iphone"]?.wrong, []); XCTAssertNil(m.message)
        await m.checkSettings(m.phones[0], fix: true); XCTAssertEqual(m.settings["pixel"]?.wrong, []); XCTAssertNil(m.busy["pixel"])
        // A test fixes them by itself and says so
        let e = DemoTransport(delay: 0.01), n = await connected(e)
        var s = RunSpec(); s.phone = "pixel"; let r = try XCTUnwrap(n.launch(s))
        while r.phase != .running { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(r.transcript.contains { $0.text == "Fixed on the phone: screen stays on while charging." }); n.stop(r); await r.task?.value
        let parked = PhoneSettings(JSONValue.parse(#"{"parked":true,"checks":[{"id":"a","title":"A","ok":false}]}"#)); XCTAssertEqual(parked?.wrong, [])
    }
    @MainActor func testTwoPhonesAtOnce() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var a = RunSpec(); a.phone = "pixel"; var b = a; b.phone = "iphone"
        let x = try XCTUnwrap(m.launch(a)), y = try XCTUnwrap(m.launch(b))
        XCTAssertNil(m.launch(a)); XCTAssertNotNil(m.message); m.message = nil
        while x.phase != .running || y.phase != .running { try await Task.sleep(nanoseconds: 5_000_000) }
        m.stop(x); await x.task?.value
        XCTAssertEqual(x.phase, .done); XCTAssertEqual(y.phase, .running); XCTAssertTrue(m.isTesting("iphone")); XCTAssertFalse(m.isTesting("pixel"))
        m.dismiss(y); XCTAssertEqual(m.active.count, 2); m.dismiss(x); XCTAssertEqual(m.active.count, 1)
        m.stop(y); await y.task?.value; XCTAssertEqual(m.runs.count, 2)
    }
    /// The window's thread has to stay free: this ticks on it while the heavy work goes on.
    @MainActor func testTheMainThreadStaysFree() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d), url = temp()
        try bigReport(20_000).write(to: url)
        var worst = 0.0, last = Date(), ticking = true
        let ticker = Task { @MainActor in while ticking { try? await Task.sleep(nanoseconds: 5_000_000); let n = Date(); worst = max(worst, n.timeIntervalSince(last)); last = n } }
        let r = m.readReports([url]); await r.task?.value
        XCTAssertEqual(m.importing?.report.findings.count, 20_001)
        print("TIMING longest pause while reading \(worst)s"); XCTAssertLessThan(worst, 0.5)
        ticking = false; await ticker.value
    }
    @MainActor func testSetupFlow() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d), f = SetupFlow(m, .addAndroid)
        let t = Task { await f.run() }
        while f.question == nil { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertEqual(f.question?.kind, .text); f.answer(.string("moto"))
        while f.question?.kind != .confirm { try await Task.sleep(nanoseconds: 2_000_000) }
        f.answer(.bool(true)); await t.value
        XCTAssertEqual(f.result?.ok, true); XCTAssertNil(f.question); XCTAssertEqual(m.phones.last?.name, "moto")
        XCTAssertEqual(m.status?.phones.count, 3); XCTAssertEqual(f.entries.last?.kind, .notice)
        let g = SetupFlow(m, .addAndroid), u = Task { await g.run() }
        while g.question == nil { try await Task.sleep(nanoseconds: 2_000_000) }
        g.cancel(); await u.value
        XCTAssertEqual(g.result?.reason, "cancelled")
        if let out = ProcessInfo.processInfo.environment["DEMO_PNG"] { try DemoScreen.png(tick: 3).write(to: URL(fileURLWithPath: out)) }
    }
    @MainActor func testScreenFeed() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d), feed = ScreenFeed()
        for p in m.phones {
            feed.start(p, d)
            while feed.frame == nil { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(ScreenFrames.size(feed.frame!)! == (180, 390))
            feed.tap(0.5, 0.5); try await Task.sleep(nanoseconds: 100_000_000); feed.stop()
        }
        XCTAssertEqual(d.log.filter { $0 == "tool:tap" }.count, 2)
    }
    func testProbePlan() {
        func f(_ c: Check, _ t: String, _ loc: [String] = []) -> Finding { Finding(id: t, title: t, detail: "", severity: .low, source: "s", locations: loc, check: c) }
        let i = DemoTransport.info
        XCTAssertEqual(Probes.plan([f(.exportedComponent, "Activity com.x.Share is exported")], info: i).calls, [ProbeCall(op: "activity", component: "com.x.Share")])
        XCTAssertEqual(Probes.plan([f(.exportedComponent, "Accounts provider", ["com.x.Accounts"])], info: i).calls, [ProbeCall(op: "query", uri: "content://com.x.accounts")])
        XCTAssertEqual(Probes.plan([f(.exportedComponent, "content://com.x.accounts/users/1 is open")], info: i).calls.map(\.uri), ["content://com.x.accounts/users/1"])
        // A similar longer name, a private component, a receiver and a stranger's address are all left alone
        for t in ["com.x.ShareExtended is exported", "com.x.PrivateActivity", "ResetReceiver is exported", "content://com.other/x"] { XCTAssertEqual(Probes.plan([f(.exportedComponent, t)], info: i).calls, [], t) }
        XCTAssertEqual(Probes.plan([f(.deepLink, "Opens shop://item?id=1. See https://owasp.org/x and intent://y")], info: i).calls, [ProbeCall(op: "deeplink", uri: "shop://item?id=1")])
        XCTAssertEqual(Probes.plan((0..<30).map { f(.deepLink, "a\($0)x://b") }, info: i).calls.count, Probes.limit)
        XCTAssertEqual(Probes.plan([f(.exportedComponent, "com.x.Share")], info: .null).calls, [])
    }
    @MainActor func testValidationWithProbes() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var able = m.features; XCTAssertTrue(able.appFiles && able.passing); able.appFiles = false; able.passing = false; able.shield = false
        XCTAssertEqual(able, BoxFeatures(probe: true, recording: true, settings: true, uninstall: true, facts: true, redirect: true, handoffs: true, alter: true, trace: true, guarded: true))
        func f(_ c: Check, _ t: String) -> Finding { Finding(id: t, title: t, detail: "", severity: .low, source: "s", check: c) }
        var s = RunSpec(); s.kind = .validation; s.phone = "pixel"; s.app = "com.x"; s.driver = .claude; s.recordScreen = true
        s.findings = [f(.exportedComponent, "com.x.Share is exported"), f(.exportedComponent, "com.x.SyncService"), f(.exportedComponent, "com.x.ResetReceiver"), f(.exportedComponent, "com.x.PrivateActivity"),
                      f(.exportedComponent, "com.x.Accounts is exported"), f(.deepLink, "shop://a"), f(.debuggable, "dbg"), f(.backup, "bak"), f(.storage, "st")]
        await m.start(s)
        let r = try XCTUnwrap(m.runs.first); XCTAssertNil(r.problem)
        XCTAssertEqual(r.outcomes.map(\.verdict), [.validated, .validated, .validated, .notReproduced, .notReproduced, .notReproduced, .inconclusive, .inconclusive, .inconclusive])
        XCTAssertTrue(r.outcomes[1].reason.contains("2 rows")); XCTAssertTrue(r.prompt.contains("First try: activity reached"), r.prompt); XCTAssertEqual(r.outcomes[0].evidence.count, 2)
        XCTAssertEqual(d.log.filter { $0 == "tool:probe_app" }.count, 4)
        XCTAssertTrue(r.prompt.contains("probe_app")); XCTAssertFalse(r.prompt.contains("dbg"))
        s.phone = "iphone"; await m.start(s)
        XCTAssertEqual(Set(m.runs.first { $0.phone == "iphone" }!.outcomes.map(\.verdict)), [.notTested]); XCTAssertEqual(d.log.filter { $0 == "tool:probe_app" }.count, 4)
    }
    /// A dropped connection is replaced. What's safe is asked again; for the rest the model is told.
    func testDroppedConnectionComesBack() async throws {
        let d = DropTransport(), notes = Locked([String]())
        let t = try await LabTools(d, patience: [0, 0, 0])
        await t.notifyReconnect { w in notes.with { $0.append(w) } }
        d.dropDuring = "screenshot"
        let a = try await t.call("screenshot"); XCTAssertFalse(a.isError); XCTAssertEqual(a.text, "ok"); XCTAssertEqual(d.count("screenshot"), 2)
        d.dropDuring = "tap"
        let b = try await t.call("tap"); XCTAssertTrue(b.isError); XCTAssertTrue(b.text.contains("isn't known")); XCTAssertEqual(d.count("tap"), 1)
        // Lost while nothing was going on: never sent, so sent once now
        d.dropNow(); try await Task.sleep(nanoseconds: 500_000_000)
        let c = try await t.call("tap"); XCTAssertFalse(c.isError); XCTAssertEqual(d.count("tap"), 2)
        XCTAssertEqual(notes.with { $0 }, Array(repeating: "The connection to the box closed: Timeout, server not responding.", count: 3))
        // Two calls at once share one new connection
        let before = d.opened; d.dropNow(); try await Task.sleep(nanoseconds: 500_000_000)
        async let x = t.call("ui_tree"), y = t.call("ui_tree"); _ = try await (x, y); XCTAssertEqual(d.opened, before + 1)
        // Gone for good
        d.refuse = true; d.dropNow(); try await Task.sleep(nanoseconds: 500_000_000)
        do { _ = try await t.call("tap"); XCTFail("should fail") } catch { XCTAssertTrue(error.localizedDescription.contains("No route"), "\(error)") }
        d.refuse = false
        let e = try await t.call("tap"); XCTAssertFalse(e.isError)
        await t.close()
        do { _ = try await t.call("tap"); XCTFail("closed") } catch {}
    }
    func testReasonsAndClock() {
        XCTAssertEqual(LabTools.reason("Processing request of type CallToolRequest\n"), "The connection to the box dropped.")
        XCTAssertEqual(LabTools.reason("Processing request of type X\nTimeout, server x not responding.\r\nProcessing request of type X\n"), "The connection to the box closed: Timeout, server x not responding.")
        let now = Date(); XCTAssertEqual(AgentRunner.elapsed(since: now.addingTimeInterval(-312), now: now), "[5 min 12 s since the test began]")
        var m: [JSONValue] = [.string("system")], shots: [Int] = []
        for i in 0..<5 { m.append(.string("tool\(i)")); AgentRunner.show(.string("img\(i)"), in: &m, &shots) }
        XCTAssertEqual(m.count, 11); XCTAssertEqual(m.compactMap(\.string).filter { $0.hasPrefix("img") }, ["img3", "img4"]); XCTAssertEqual(m[9].string, "tool4")
        let a = SSHTransport(BoxConnection()).arguments("x", .lab); XCTAssertTrue(a.contains("ControlMaster=auto"))
    }

    @MainActor func testRunAgain() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var s = RunSpec(); s.kind = .validation; s.phone = "pixel"; s.app = "com.x"; s.driver = .claude; s.prompt = "look at login"
        s.uninstallAfter = true; s.recordScreen = true; s.turnOffAfter = true
        s.findings = try ScanImport.parse(Data(sarif.utf8), fileName: "a.sarif"); s.reports = [("a.sarif", Data(sarif.utf8))]
        await m.start(s)
        let r = try XCTUnwrap(m.runs.first); XCTAssertEqual(r.ending, .finished); XCTAssertEqual(r.saved, true)
        // Removed after the capture was stopped and before the phone was turned off
        let l = d.log.filter { ["tool:stop_capture", "tool:uninstall_app", "tool:stop_phone"].contains($0) }
        XCTAssertEqual(l, ["tool:stop_capture", "tool:uninstall_app", "tool:stop_phone"])
        XCTAssertTrue(m.store.transcript(r).contains { $0.text.contains("kept a copy") })
        // Survives being written and read back
        let again = m.store.spec(try XCTUnwrap(m.store.list().first))
        XCTAssertEqual(again.prompt, "look at login"); XCTAssertEqual(again.findings.sorted { $0.id < $1.id }, s.findings.sorted { $0.id < $1.id }); XCTAssertEqual(again.reports.map(\.data), [Data(sarif.utf8)])
        XCTAssertTrue(again.uninstallAfter && again.recordScreen && again.turnOffAfter && !again.resetApp)
        XCTAssertNil(m.rerunBlocked(r))
        let live = await m.rerun(r); let run = try XCTUnwrap(live)
        XCTAssertNotNil(m.rerunBlocked(r))            // the phone is busy now
        while run.phase != .done { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(m.runs.count, 2); XCTAssertEqual(run.record.outcomes.count, 5); XCTAssertNotEqual(run.record.id, r.id); XCTAssertEqual(run.record.driver, "Claude")
        XCTAssertTrue(run.transcript.contains { $0.text.contains("put back from the box's copy") })
        XCTAssertEqual(run.record.prompt, r.prompt)   // not wrapped twice
        var gone = r; gone.phone = "other"; XCTAssertTrue(m.rerunBlocked(gone)!.contains("isn't set up")); gone = r; gone.driver = "Old"; gone.setup = nil; XCTAssertTrue(m.rerunBlocked(gone)!.contains("Old"))
        await m.edit(r); XCTAssertEqual(m.draft.prompt, "look at login"); XCTAssertEqual(m.draftDriver, Driver.claude.id)
    }
    func testMarkdown() {
        let m = #"""
        # `com.x` — session ##
        | | |
        |---|---|
        | Window | 11:05 → 11:09 |
        | Bars | `a|b` and c\|d |

        ## Hosts
        Two lines
        together

        | Host | Requests |
        |:---|---:|
        | `a.example` | 87 |
        | short |
        | too | many | cells |
        - **One**
          carried on
          - nested
        1. first
        2) second
        > Note: a
        > b
        ---
        ```swift
        let x = "| not a table |"
        ```
        a | b, not a table
        -5 degrees, #hashtag
        """#
        XCTAssertEqual(MarkdownBlock.parse(m), [
            .heading(1, "`com.x` — session"),
            .table(header: ["", ""], rows: [["Window", "11:05 → 11:09"], ["Bars", "`a|b` and c|d"]]),
            .heading(2, "Hosts"), .paragraph("Two lines\ntogether"),
            .table(header: ["Host", "Requests"], rows: [["`a.example`", "87"], ["short", ""], ["too", "many | cells"]]),
            .item(level: 0, marker: nil, text: "**One**\ncarried on"), .item(level: 1, marker: nil, text: "nested"),
            .item(level: 0, marker: "1.", text: "first"), .item(level: 0, marker: "2.", text: "second"),
            .quote("Note: a\nb"), .rule, .code("let x = \"| not a table |\""),
            .paragraph("a | b, not a table\n-5 degrees, #hashtag")])
        XCTAssertEqual(MarkdownBlock.parse(""), []); XCTAssertEqual(MarkdownBlock.parse("```\nopen"), [.code("open")])
        XCTAssertEqual(MarkdownBlock.parse("18 requests\n\nHosts (requests):\n- a (1)").count, 3)
        for s in ["|", "||", "|\n|-|", "|-|\n|-|\n|", "\\", "a|\\\n-|-\nx|\\", "- ", "#", "> "] { _ = MarkdownBlock.parse(s) }   // must not crash
        if let f = ProcessInfo.processInfo.environment["MD_FILE"], let s = try? String(contentsOfFile: f, encoding: .utf8) {
            for b in MarkdownBlock.parse(s) { print("MD", String(describing: b).prefix(150)) }
        }
    }
    func testEndingsAndOldRuns() throws {
        // As an early version saved a dropped connection
        let j = #"{"app":"com.example.news","driver":"LM Studio","ended":"2026-12-28T15:27:49Z","folder":"20261228-101716-pixel-x","id":"11111111-2222-4333-8444-555555555555","kind":"capture","label":"x","outcomes":[],"phone":"pixel","problem":"Processing request of type CallToolRequest","prompt":"Open it","reports":[],"started":"2026-12-28T15:17:14Z","summary":"s"}"#
        let store = RunStore(temp()), dir = store.root.appendingPathComponent("11111111-2222-4333-8444-555555555555")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("files"), withIntermediateDirectories: true)
        try Data(j.utf8).write(to: dir.appendingPathComponent("run.json")); try Data([1]).write(to: dir.appendingPathComponent("files/screen.mp4"))
        var r = try XCTUnwrap(store.list().first)
        XCTAssertEqual(r.ending, .early); XCTAssertTrue(r.problemText!.contains("connection to the box dropped"))
        let s = store.spec(r); XCTAssertEqual(s.prompt, "Open it"); XCTAssertTrue(s.recordScreen); XCTAssertFalse(s.uninstallAfter)
        r.problem = "The files are still on the box: x"; XCTAssertEqual(r.ending, .failed); r.problem = "x"; r.folder = nil; XCTAssertEqual(r.ending, .failed)
        r.saved = true; XCTAssertEqual(r.ending, .early); r.problem = nil; XCTAssertEqual(r.ending, .finished)
        r.kind = .validation; r.prompt = "Use the app.\n\nFrom the person: be gentle"; XCTAssertEqual(store.spec(r).prompt, "be gentle"); r.prompt = "Use the app."; XCTAssertEqual(store.spec(r).prompt, "")
    }

    @MainActor func testFailedStartIsRecorded() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        d.world.with { $0.capturing["pixel"] = "x" }
        var s = RunSpec(); s.phone = "pixel"; await m.start(s)
        XCTAssertEqual(m.runs.first?.problem, "pixel is already capturing"); XCTAssertEqual(m.runs.first?.ending, .failed); XCTAssertFalse(d.log.contains("tool:stop_capture"))
    }
    @MainActor func testSettingsPersistAndDemoDoesNot() async {
        let base = temp(), a = AppModel(base: base, secrets: Secrets())
        var d = Driver.lmStudio; d.model = "qwen"; a.save(d, apiKey: "")
        XCTAssertEqual(AppModel(base: base, secrets: Secrets()).drivers.first { $0.id == d.id }?.model, "qwen")
        await a.connectDemo(); a.remove(.claude)
        XCTAssertEqual(AppModel(base: base, secrets: Secrets()).drivers.count, 3)
    }

    // MARK: App facts and rule lists

    func testFactWords() {
        func m(_ t: String, _ c: [Int] = []) -> Fact? { Check.match(title: t, detail: "", cwes: c) == .appFact ? Fact.match(title: t) : nil }
        XCTAssertEqual(m("Vulnerable to Tapjacking", [1021]), .coveredTouches)
        XCTAssertEqual(m("Allows cleartext traffic", [319]), .cleartextAllowed)
        XCTAssertEqual(m("Clear text traffic is Enabled For App"), .cleartextAllowed)
        XCTAssertEqual(m("Application transport security disabled", [319]), .cleartextAllowed)
        XCTAssertEqual(m("Supports a vulnerable minimum OS version"), .oldOS)
        XCTAssertEqual(m("Registers deep link without verification", [939]), .unverifiedLinks)
        XCTAssertEqual(m("Exported component protected with normal-level permission", [926]), .guardPermission)
        XCTAssertEqual(m("Embeds a private key or keystore in the app", [321]), .privateKey)
        XCTAssertNil(m("HTTP URLs found in the app", [319])); XCTAssertEqual(Check.match(title: "HTTP URLs found in the app", detail: "", cwes: [319]), .cleartext)
        XCTAssertNil(Check.match(title: "Can disable task pinning", detail: "", cwes: []))
        XCTAssertEqual(Check.match(title: "Missing certificate pinning", detail: "", cwes: [295]), .notPinned)
        XCTAssertEqual(Check.match(title: "Redirects incoming Intents", detail: "", cwes: [20]), .intentRedirect)
    }

    func testRuleList() throws {
        let list = try RuleList.read(Data(#"{"name":"Mine","rules":[{"rule":"a/tasks","check":"none"},{"rule":"a/min","check":"appFact","fact":"oldOS","limit":33},{"rule":"a/new","check":"brandNew"},{"rule":"a/odd","check":"appFact","fact":"brandNew"},{"rule":"a/two","check":"logs"},{"rule":"a/two","tool":"T2","check":"storage"}]}"#.utf8))
        func f(_ rule: String, _ tool: String = "T") -> Finding { Finding(id: rule + tool, title: "Certificate pinning", detail: "", severity: .high, source: tool, check: .notPinned, rule: rule) }
        let r = list.apply(to: [f("a/tasks"), f("a/min"), f("a/new"), f("a/odd"), f("a/two"), f("a/two", "T2"), f("other")])
        XCTAssertEqual(r.map(\.check), [nil, .appFact, nil, nil, .logs, .storage, .notPinned])
        XCTAssertEqual(r.map(\.ruled), [.nothing, .matched, .later, .later, .matched, .matched, nil])
        XCTAssertEqual(r[1].limit, 33)
        let box = BoxFeatures(facts: true)
        XCTAssertEqual(r.map { readiness($0, box) }, ["Nothing to test", "Now", "Not built yet", "Not built yet", "After a box update", "After a box update", "Now"])
        XCTAssertEqual(IssueType.group(r).filter(\.open).count, 0); XCTAssertFalse(IssueType.group([r[0]])[0].suggested)
        XCTAssertThrowsError(try RuleList.read(Data("{}".utf8)))
        XCTAssertEqual(try JSONDecoder().decode(Finding.self, from: JSONEncoder().encode(r[1])), r[1])
    }

    private func fact(_ k: Fact, code: String? = nil, detail: String = "", at: String = "", tags: [String: [String]] = [:], limit: Int? = nil) -> Finding {
        var f = Finding(id: "f", title: "t", detail: detail, severity: .medium, source: "s", locations: at.isEmpty ? [] : [at], check: .appFact, tags: tags, code: code, fact: k)
        f.limit = limit; return f
    }
    private func judge(_ f: Finding, _ facts: String, _ answer: String? = nil, more: String = "", android: Bool = true) -> Verdict {
        let key = Facts.look(f)?["id"]?.string ?? "none"
        let a = JSONValue.parse("{\"app_facts\":{\"facts\":\(facts),\"answers\":{\(JSONValue.string(key).line):\(answer ?? "null")}}\(more)}")!
        let o = Judge.judge(f, analysis: a, android: android, box: BoxFeatures(probe: true, facts: true, redirect: true))
        XCTAssertFalse(o.reason.isEmpty); return o.verdict
    }
    func testFactVerdicts() {
        XCTAssertEqual(judge(fact(.cleartextAllowed), #"{"network":{"cleartext":true}}"#), .validated)
        XCTAssertEqual(judge(fact(.cleartextAllowed), #"{"network":{"cleartext":false,"cleartext_domains":["a.b"]}}"#), .validated)
        XCTAssertEqual(judge(fact(.cleartextAllowed), #"{"network":{"cleartext":false,"cleartext_domains":[]}}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.cleartextAllowed), #"{"network":{"cleartext":true,"config_unreadable":true}}"#), .inconclusive)
        XCTAssertEqual(judge(fact(.cleartextAllowed), #"{}"#, android: false), .inconclusive)
        XCTAssertEqual(judge(fact(.cleartextAllowed), #"{"cleartext":false,"cleartext_domains":[]}"#, android: false), .notReproduced)
        XCTAssertEqual(judge(fact(.oldOS), #"{"min_sdk":24}"#), .validated); XCTAssertEqual(judge(fact(.oldOS, limit: 24), #"{"min_sdk":24}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.oldOS), #"{"min_os":"13.0"}"#, android: false), .inconclusive); XCTAssertEqual(judge(fact(.oldOS, limit: 15), #"{"min_os":"13.0"}"#, android: false), .validated)
        XCTAssertEqual(judge(fact(.unverifiedLinks), #"{"links":{"web":["a.b"],"asks_to_verify":[]}}"#), .validated)
        XCTAssertEqual(judge(fact(.unverifiedLinks), #"{"links":{"web":["a.b"],"asks_to_verify":["a.b"],"verified":{"a.b":"none"}}}"#), .partial)
        XCTAssertEqual(judge(fact(.unverifiedLinks), #"{"links":{"web":["a.b"],"asks_to_verify":["a.b"],"verified":{"a.b":"verified"}}}"#), .notReproduced)
        let paths = fact(.filePaths, at: "res/res/xml/p.xml:3")
        XCTAssertEqual(Facts.look(paths)?["file"]?.string, "res/res/xml/p.xml")
        XCTAssertEqual(judge(paths, "{}", #"{"found":true,"whole_folders":["external-path"],"used_by":[{"provider":"P","exported":false}]}"#), .partial)
        XCTAssertEqual(judge(paths, "{}", #"{"found":true,"whole_folders":["external-path"],"used_by":[]}"#), .notReproduced)
        XCTAssertEqual(judge(paths, "{}", #"{"found":false}"#), .notReproduced); XCTAssertEqual(judge(paths, "{}"), .inconclusive)
        let touch = fact(.coveredTouches, code: "<TextView android:id=\"@+id/dialogTitle\"/>", at: "res/res/layout/a.xml:4")
        XCTAssertEqual(Facts.look(touch)?["view"]?.string, "dialogTitle")
        XCTAssertEqual(judge(touch, "{}", #"{"found":true,"filters_touches":false}"#), .partial); XCTAssertEqual(judge(touch, "{}", #"{"found":true,"filters_touches":true}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.privateKey), #"{"private_keys":{"keys":[],"only_header_in":["classes.dex"]}}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.privateKey), #"{"private_keys":{"keys":[{"file":"a.pem","kind":"private key"}]}}"#), .validated)
        XCTAssertEqual(judge(fact(.privateKey), #"{"app_file":"no file"}"#, android: false), .inconclusive)
        let perm = ["Permission": ["android.permission.CAMERA"]]
        XCTAssertEqual(judge(fact(.missingPermission, tags: perm), #"{"requested_permissions":[]}"#), .partial)
        XCTAssertEqual(judge(fact(.missingPermission, tags: perm), #"{"requested_permissions":[]}"#, more: #","device_log":{"permissions_refused":{"android.permission.CAMERA":2}}"#), .validated)
        XCTAssertEqual(judge(fact(.missingPermission, tags: perm), #"{"requested_permissions":["android.permission.CAMERA"]}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.unusedPermission, tags: perm), #"{"requested_permissions":["android.permission.CAMERA"]}"#), .partial)
        XCTAssertEqual(judge(fact(.unusedPermission, tags: perm), #"{"requested_permissions":["android.permission.CAMERA"]}"#, more: #","permission_use":{"used":{"android.permission.CAMERA":"2s"}}"#), .notReproduced)
        let unknown = fact(.unknownPermission, detail: "The app requests an unknown permission `com.made.UP`.")
        XCTAssertEqual(judge(unknown, #"{"requested_permissions":["com.made.UP"]}"#, more: #","app_info":{"permission_levels":{"com.made.UP":"unknown"}}"#), .validated)
        XCTAssertEqual(judge(unknown, #"{"requested_permissions":["com.made.UP"]}"#, more: #","app_info":{"permission_levels":{"com.made.UP":"normal"}}"#), .notReproduced)
        let act = "<activity\n android:name=\"com.x.Main\"\n android:exported=\"true\">\n <action android:name=\"other\"/>"
        let odd = fact(.manifestEntry, code: act, detail: "Attribute android:windowSoftInputMode=`a|b`: value doesn`t match")
        XCTAssertEqual(Facts.look(odd)?["name"]?.string, "com.x.Main"); XCTAssertEqual(Facts.look(odd)?["attribute"]?.string, "android:windowSoftInputMode")
        XCTAssertEqual(judge(odd, "{}", #"{"count":1,"with_attribute":1}"#), .validated); XCTAssertEqual(judge(odd, "{}", #"{"count":1,"with_attribute":0}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.manifestRepeated, code: act), "{}", #"{"count":2}"#), .validated)
        XCTAssertEqual(judge(fact(.exportedEntry, code: act), "{}", #"{"count":1,"with_attribute":1,"value":"True"}"#), .validated)
        XCTAssertEqual(judge(fact(.taskHijacking), #"{"target_sdk":27,"single_task":["A"]}"#), .partial); XCTAssertEqual(judge(fact(.taskHijacking), #"{"target_sdk":33,"single_task":["A"]}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.stackProtection), #"{"program":{"stack_protection":false}}"#, android: false), .validated)
        XCTAssertEqual(judge(fact(.stackProtection), "{}"), .notTested); XCTAssertEqual(judge(fact(.coveredTouches), "{}", android: false), .notTested)
        for (l, v) in [("normal", Verdict.validated), ("unknown", .validated), ("dangerous", .partial), ("signature", .notReproduced)] {
            XCTAssertEqual(judge(fact(.guardPermission, code: act), "{}", more: #","app_info":{"exposed":[{"kind":"activity","name":"com.x.Main","permission":"com.x.P"}],"permission_levels":{"com.x.P":""# + l + #""}}"#), v)
        }
        // A finding that names the component only in code has nothing in its text
        XCTAssertNotNil(Facts.look(fact(.privateKey)))
    }
    @MainActor func testValidationReadsFacts() async throws {
        let d = DemoTransport(delay: 0.01), m = await connected(d)
        var s = RunSpec(); s.kind = .validation; s.phone = "pixel"; s.app = "com.x"; s.driver = .claude
        let secret = Finding(id: "h", title: "hard", detail: "", severity: .low, source: "s", check: .hardcodedSecret, code: "k = \"TOP-SECRET-1\"")
        let jump = Finding(id: "j", title: "com.x.Share redirects", detail: "", severity: .low, source: "s", check: .intentRedirect)
        s.findings = [fact(.cleartextAllowed), secret, jump, fact(.unverifiedLinks)].enumerated().map { var f = $1; f.id = "\($0)"; return f }
        await m.start(s)
        let r = try XCTUnwrap(m.runs.first); XCTAssertNil(r.problem)
        XCTAssertEqual(r.outcomes.map(\.verdict), [.validated, .validated, .validated, .partial], "\(r.outcomes.map(\.reason))")
        XCTAssertEqual(d.log.filter { $0 == "tool:app_facts" }.count, 1); XCTAssertEqual(d.log.filter { $0 == "tool:probe_redirect" }.count, 1)
        XCTAssertTrue(r.prompt.contains("redirect redirected"), r.prompt)
        let said = m.store.transcript(r).map(\.text).joined(); XCTAssertFalse(said.contains("TOP-SECRET")); XCTAssertTrue(said.contains("12 characters, not shown"))
        // An iPhone's facts are read too, and the Android-only ones say so
        s.phone = "iphone"; await m.start(s)
        XCTAssertEqual(m.runs.first { $0.phone == "iphone" }!.outcomes.filter { $0.verdict == .notTested }.count, 2)
        XCTAssertEqual(d.log.filter { $0 == "tool:app_facts" }.count, 2)
    }
    @MainActor func testLoadingARuleList() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), u = dir.appendingPathComponent("mine.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"name":"Mine","rules":[{"rule":"r","check":"cleartext"},{"rule":"q","check":"none"}]}"#.utf8).write(to: u)
        let m = AppModel(base: dir, secrets: Secrets())
        let f = [Finding(id: "1", title: "a", detail: "", severity: .low, source: "s", rule: "r"), Finding(id: "2", title: "b", detail: "", severity: .low, source: "s", check: .cleartext, rule: "q")]
        m.bench.add(PendingImport(findings: f), f); XCTAssertEqual(m.bench.on, ["2"])
        m.loadRules(u); XCTAssertEqual(m.bench.findings.map(\.check), [.cleartext, nil]); XCTAssertEqual(m.bench.on, ["1"])
        XCTAssertEqual(AppModel(base: dir, secrets: Secrets()).rules?.name, "Mine")
        m.removeRules(); XCTAssertNil(AppModel(base: dir, secrets: Secrets()).rules)
        try Data("[]".utf8).write(to: u); m.loadRules(u); XCTAssertNil(m.rules); XCTAssertNotNil(m.message)
    }
    func testHardcodedValue() {
        var f = Finding(id: "h", title: "Contains hardcoded credentials", detail: "", severity: .medium, source: "s", check: .hardcodedSecret, code: "map.put(\"api_key\", \"abc\\\"DEF-1234567\");")
        XCTAssertEqual(Facts.literal(f), "abc\"DEF-1234567")
        let q = Facts.looks([f, f]); XCTAssertEqual(q.map(\.count), [1])
        XCTAssertFalse(Facts.shown(q[0]).contains("DEF")); XCTAssertFalse((q[0][0]["id"]?.string ?? "").contains("DEF"))
        XCTAssertEqual(judge(f, "{}", #"{"found":true,"file":"classes.dex"}"#), .partial); XCTAssertEqual(judge(f, "{}", #"{"found":false}"#), .notReproduced)
        f.code = "<string name=\"google_api_key\">AIzaXYZ-123</string>"; XCTAssertEqual(Facts.literal(f), "AIzaXYZ-123")
        f.code = "read(key)"; XCTAssertEqual(judge(f, "{}"), .inconclusive)
        let many = (0..<700).map { i in Finding(id: "\(i)", title: "", detail: "", severity: .low, source: "", check: .hardcodedSecret, code: "\"value-number-\(i)\"") }
        XCTAssertEqual(Facts.looks(many).map(\.count).max(), 90); XCTAssertEqual(Facts.looks(many).map(\.count).reduce(0, +), 700)
        XCTAssertTrue(Facts.looks([]).isEmpty); XCTAssertEqual(Facts.looks([fact(.oldOS)]).count, 1)
    }

    func testIntentRedirect() {
        var f = Finding(id: "r", title: "Redirects incoming Intents", detail: "", severity: .high, source: "s", locations: ["src/com/x/Share.java:9"], check: .intentRedirect,
                        code: "Intent i = getIntent().getParcelableExtra(\"next\");", flow: ["src/com/x/Share.java: s = getIntent().getStringExtra(\"pkgName\")", "startActivity(i)"])
        XCTAssertEqual(Probes.redirectKeys(f), ["next": "intent", "pkgName": "package"])
        let info = JSONValue.parse(#"{"exposed":[{"kind":"activity","name":"com.x.Share","permission":null}],"not_exposed":["com.x.Private"]}"#)!
        let p = Probes.plan(f, info: info); XCTAssertEqual(p.count, 1); XCTAssertEqual(p[0].tool, "probe_redirect")
        XCTAssertEqual(p[0].arguments(phone: "pix", app: "com.x")["keys"]?["next"]?.string, "intent"); XCTAssertNil(p[0].arguments(phone: "pix", app: "com.x")["op"])
        func v(_ status: String, _ extra: String = "") -> Outcome {
            Judge.judge(f, analysis: JSONValue.parse(#"{"app_info":"# + info.line + #","probes":[{"request":{"op":"redirect","component":"com.x.Share"},"status":""# + status + "\"" + extra + #","file":"probe/02-redirect.json"}]}"#)!, android: true, box: BoxFeatures(probe: true, redirect: true))
        }
        XCTAssertEqual(v("redirected").verdict, .validated); XCTAssertEqual(v("reached").verdict, .inconclusive); XCTAssertEqual(v("denied").verdict, .notReproduced)
        XCTAssertTrue(v("reached", #","android_sdk":36"#).reason.contains("Android 16")); XCTAssertFalse(v("reached").reason.contains("common names"))
        f.code = nil; f.flow = []; XCTAssertEqual(Probes.plan(f, info: info)[0].keys, Probes.usualKeys); XCTAssertTrue(v("reached").reason.contains("common names"))
        f.locations = ["src/com/x/Private.java:9"]; XCTAssertTrue(Probes.plan(f, info: info).isEmpty); XCTAssertEqual(v("reached").verdict, .notReproduced)
        XCTAssertEqual(Judge.judge(f, analysis: .null, android: true, box: BoxFeatures(probe: true)).verdict, .notTested)
    }
    /// What the first real run got wrong
    func testLessonsFromTheFirstRun() throws {
        // The scanner printed an object, not a value
        var f = Finding(id: "i", title: "Contains hardcoded cryptographic IVs", detail: "", severity: .medium, source: "s", check: .hardcodedSecret, code: "\"java.security.SecureRandom@1d53773\"")
        XCTAssertNil(Facts.look(f)); XCTAssertEqual(judge(f, "{}"), .inconclusive)
        f.code = "new byte[] {0x41,0x42,0x43,0x44,0x45,0x46}"; XCTAssertEqual(Facts.look(f)?["text"]?.string, "ABCDEF")
        f.code = "byte[] iv = {1, -1, (byte) 0xff, 0, 7, 9}"; XCTAssertEqual(Facts.bytes(f) ?? [], [1, 255, 255, 0, 7, 9]); XCTAssertEqual(Facts.look(f)?["hex"]?.string, "01ffff000709")
        XCTAssertFalse(Facts.shown([.object(Facts.look(f)!)]).contains("01ffff")); f.code = "new byte[] {a, b, c}"; XCTAssertNil(Facts.look(f))
        // An attribute with another value isn't what the finding says
        let act = "<activity android:name=\"com.x.Main\">", d = "Attribute android:windowSoftInputMode=`adjustPan|adjustResize`: value doesn`t match"
        XCTAssertEqual(judge(fact(.manifestEntry, code: act, detail: d), "{}", #"{"count":1,"with_attribute":1,"value":"48"}"#), .validated)
        XCTAssertEqual(judge(fact(.manifestEntry, code: act, detail: d), "{}", #"{"count":1,"with_attribute":1,"value":"32"}"#), .notReproduced)
        XCTAssertEqual(judge(fact(.manifestEntry, code: act, detail: "Attribute android:launchMode=`odd`: x"), "{}", #"{"count":1,"with_attribute":1,"value":"9"}"#), .partial)
        // An app may switch its own components without a permission
        let sw = fact(.missingPermission, tags: ["Permission": ["android.permission.CHANGE_COMPONENT_ENABLED_STATE"]])
        XCTAssertEqual(judge(sw, #"{"requested_permissions":[]}"#), .partial)
        XCTAssertEqual(judge(sw, #"{"requested_permissions":[]}"#, more: #","components_switched":{"on":["A"],"off":[]}"#), .notReproduced)
        // A component that's switched off isn't closed to other apps
        let ex = Finding(id: "e", title: "Improperly exported component", detail: "com.x.Late is exported", severity: .high, source: "s", check: .exportedComponent)
        XCTAssertEqual(Judge.judge(ex, analysis: JSONValue.parse(#"{"app_info":{"exposed":[],"not_exposed":[],"exposed_when_on":["com.x.Late"]}}"#)!, android: true, box: BoxFeatures(probe: true)).verdict, .inconclusive)
    }
    func testRedirectIntoTheAppsOwnLink() throws {
        let sarif = #"{"runs":[{"tool":{"driver":{"name":"T","rules":[{"id":"r","shortDescription":{"text":"Redirects incoming Intents"}}]}},"results":[{"ruleId":"r","message":{"text":"m"},"locations":[{"physicalLocation":{"artifactLocation":{"uri":"src/com/x/Share.java"},"region":{"startLine":9,"snippet":{"text":"Intent i = getIntent();"}},"contextRegion":{"snippet":{"text":"s = extras.getString(\"link\"); i.setData(Uri.parse(\"shop://page/\" + s)); startActivity(i);"}}}}],"codeFlows":[{"threadFlows":[{"locations":[{"location":{"physicalLocation":{"region":{"snippet":{"text":"i"}}}}}]}]}]}]}]}"#
        let f = try XCTUnwrap(ScanImport.parse(Data(sarif.utf8), fileName: "a").first)
        XCTAssertEqual(f.check, .intentRedirect); XCTAssertEqual(Probes.redirectKeys(f), ["link": "text"]); XCTAssertEqual(Probes.ownLink(f), "shop://page/")
        func v(_ started: String) -> Outcome { Judge.judge(f, analysis: JSONValue.parse(#"{"app_info":{"exposed":[{"kind":"activity","name":"com.x.Share","permission":null}]},"probes":[{"request":{"op":"redirect","component":"com.x.Share"},"status":"reached","then_started":["# + started + #"]}]}"#)!, android: true, box: BoxFeatures(probe: true, redirect: true)) }
        XCTAssertEqual(v(#"{"dat":"shop://page/..."}"#).verdict, .partial); XCTAssertEqual(v("").verdict, .inconclusive); XCTAssertEqual(v(#"{"cmp":"com.x/.Other"}"#).verdict, .inconclusive); XCTAssertTrue(v("").reason.contains("shop://page/"))
    }
    func testTriesThatShowedNothingAreRepeated() {
        let info = JSONValue.parse(#"{"exposed":[{"kind":"activity","name":"com.x.Share","permission":null},{"kind":"service","name":"com.x.Sync","permission":null}]}"#)!
        func f(_ c: Check, _ n: String) -> Finding { Finding(id: n, title: "\(n) is exported", detail: "", severity: .low, source: "s", check: c) }
        let all = [f(.exportedComponent, "com.x.Share"), f(.exportedComponent, "com.x.Sync"), f(.intentRedirect, "com.x.Share")]
        let first = Probes.plan(all, info: info).calls.map { ($0, JSONValue.object(["status": .string("reached")])) }
        XCTAssertEqual(Probes.again(all, info: info, tries: first.map { (call: $0.0, result: $0.1) }).map(\.op), ["redirect"])
        XCTAssertEqual(Probes.again(all, info: info, tries: []).count, 3)
    }
    func testDeniedBehindWeakPermission() {
        let f = Finding(id: "e", title: "Improperly exported component", detail: "com.x.Share is exported", severity: .high, source: "s", check: .exportedComponent)
        func v(_ l: String) -> Verdict {
            Judge.judge(f, analysis: JSONValue.parse(#"{"app_info":{"exposed":[{"kind":"activity","name":"com.x.Share","permission":"com.x.P"}],"permission_levels":{"com.x.P":""# + l + #""}},"probes":[{"request":{"op":"activity","component":"com.x.Share"},"status":"denied"}]}"#)!, android: true, box: BoxFeatures(probe: true)).verdict
        }
        XCTAssertEqual(v("normal"), .partial); XCTAssertEqual(v("unknown"), .partial); XCTAssertEqual(v("signature"), .notReproduced)
    }
}

/// A box whose connection drops on request.
final class DropTransport: Transport, @unchecked Sendable {
    final class Ch: LineChannel, @unchecked Sendable {
        let lines: AsyncStream<String>; let out: AsyncStream<String>.Continuation; let on: (String, Ch) -> Void
        var errorText: String { "Processing request of type CallToolRequest\nTimeout, server not responding.\nProcessing request of type CallToolRequest\n" }
        init(_ f: @escaping (String, Ch) -> Void) { on = f; (lines, out) = AsyncStream.makeStream() }
        func send(_ l: String) { on(l, self) }
        func close() { out.finish() }
        func terminate() { out.finish() }
    }
    private let calls = Locked([String]()); private let state = Locked((open: 0, last: Ch?.none))
    var dropDuring = "", refuse = false
    var opened: Int { state.with { $0.open } }
    func count(_ s: String) -> Int { calls.with { $0.filter { $0 == s }.count } }
    func dropNow() { state.with { $0.last }?.close() }
    func open(_ c: String, as u: BoxUser) throws -> LineChannel {
        if refuse { throw LabError("No route to host") }
        let ch = Ch { [self] l, ch in
            guard let j = JSONValue.parse(l), let id = j["id"]?.int else { return }
            let n = j["params"]?["name"]?.string ?? ""; if !n.isEmpty { calls.with { $0.append(n) } }
            if !n.isEmpty, n == dropDuring { dropDuring = ""; ch.close(); return }
            ch.out.yield(#"{"jsonrpc":"2.0","id":\#(id),"result":{"content":[{"type":"text","text":"ok"}]}}"#)
        }
        state.with { $0.open += 1; $0.last = ch }
        return ch
    }
    func run(_ c: String, as u: BoxUser, input: String?, timeout: TimeInterval) async -> CommandResult { CommandResult(status: 0) }
    func fetchRun(_ f: String, to d: URL) async -> CommandResult { CommandResult(status: 0) }
    func send(_ f: URL, to c: String, as u: BoxUser) async -> CommandResult { CommandResult(status: 0) }
    func terminalCommand(_ c: String, as u: BoxUser) -> String { "" }
}
