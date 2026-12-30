import SwiftUI
import UniformTypeIdentifiers
import LabKit

extension Verdict {
    var icon: String { switch self { case .validated: return "checkmark.seal.fill"; case .partial: return "circle.lefthalf.filled"; case .notReproduced: return "xmark.shield.fill"; case .inconclusive: return "questionmark.circle"; case .notTested: return "circle.dashed" } }
}
extension PathState.Standing {
    var color: Color { switch self { case .valid: return .red; case .blocked: return .green; case .open: return .secondary } }
    var icon: String { switch self { case .valid: return "checkmark.seal.fill"; case .blocked: return "xmark.shield.fill"; case .open: return "circle.dashed" } }
}

/// Attack paths from a report, coloured by what tests have shown about each piece.
struct AttackPathsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @State private var importing = false
    @State private var generating = false
    @State private var shown: String?
    @State private var chain: String?
    @State private var route: String?
    @State private var node: String?
    @State private var zoom = 1.0
    @State private var removing = false

    private var map: AttackMap? { model.maps.first { $0.id == shown } ?? model.maps.first }

    var body: some View {
        Group {
            if let map { page(PathState(map, runs: model.runs)) } else { empty }
        }
        .navigationTitle("Attack Paths")
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "md") ?? .data, .json, .html, .data], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { read(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in read(urls); return !urls.isEmpty }
        .sheet(isPresented: $generating) { GenerateSheet { shown = $0; pick(nil) } }
    }
    private func read(_ urls: [URL]) {
        Task { if let id = await model.importPaths(urls, into: map?.id) { shown = id; pick(nil) } }
    }
    private func pick(_ c: String?) { chain = c; route = nil; node = nil }

    private var empty: some View {
        VStack(spacing: 14) {
            ContentUnavailableView("Import or generate attack paths", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                   description: Text("Choose an attack path result (.json), or a report (.md) with its triage page (.html), if there is one: that says which hosts and code each weakness is about. Or have a model write one from scan files or the app itself."))
            HStack {
                Button("Choose Files…") { importing = true }.buttonStyle(.borderedProminent)
                Button("Generate…") { generating = true }
                Button("Show an Example") { model.save(.example); shown = AttackMap.example.id }
            }
        }.padding(.bottom, 40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
    }

    private func page(_ s: PathState) -> some View {
        let lead = s.routes.first { $0.id == route } ?? s.best(chain), layout = PathLayout(s.map)
        return HSplitView {
            VStack(spacing: 0) { sidebar(s) }.frame(minWidth: 250, idealWidth: 290, maxWidth: 380, maxHeight: .infinity)
            VStack(spacing: 0) {
                header(s, lead).padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                ScrollView([.horizontal, .vertical]) {
                    PathGraph(state: s, layout: layout, chain: chain, lead: lead, node: $node).scaleEffect(zoom, anchor: .topLeading)
                        .frame(width: layout.width * zoom, height: layout.height * zoom, alignment: .topLeading)
                }.frame(minHeight: 260, maxHeight: .infinity)
                Divider()
                Legend().padding(.horizontal, 16).padding(.vertical, 8)
                Divider()
                PieceList(state: s, title: listTitle(s, lead), pieces: listed(s, lead)).frame(minHeight: 200, idealHeight: 260, maxHeight: 320)
            }.frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
        }
        .confirmationDialog("Remove \(s.map.title)?", isPresented: $removing) {
            Button("Remove", role: .destructive) { model.remove(s.map); shown = nil; pick(nil) }
        } message: { Text("The tests you ran stay in Results.") }
    }

    private func sidebar(_ s: PathState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Report", selection: Binding(get: { s.map.id }, set: { shown = $0; pick(nil) })) {
                    ForEach(model.maps) { Text($0.version.isEmpty ? $0.title : "\($0.title) \($0.version)").tag($0.id) }
                }.labelsHidden()
                HStack { Button("Generate…") { generating = true }; Button("Import…") { importing = true }; Button("Remove…") { removing = true } }.controlSize(.small)
                Button("Export Report") { if let u = model.export(s.map) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }.controlSize(.small)
                    .help("Saves a web page, Markdown, a scalable picture (SVG) and JSON with the results so far, in Downloads. Import the JSON to get it all back.")
                if let m = s.map.made { Text("Written by \(m.model) in \(m.metrics.summary). \(m.unseen) of \(m.weaknesses) weaknesses have evidence that isn't in its input.").font(.callout).foregroundStyle(.secondary) }
                if s.map.files.count == 1, s.map.files.first?.name.lowercased().hasSuffix(".json") != true { Text("Import the triage page too, so tests know which hosts and code to look for.").font(.callout).foregroundStyle(.secondary) }
            }.padding(12)
            Divider()
            List(selection: Binding<String?>(get: { chain ?? "all" }, set: { pick($0 == "all" ? nil : $0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("All paths").font(.headline)
                    Text(overview(s)).font(.callout).foregroundStyle(.secondary)
                }.padding(.vertical, 4).tag("all")
                ForEach(s.chains) { PathRow(chain: $0.chain, best: $0.best).tag($0.id) }
            }
        }
    }
    private func overview(_ s: PathState) -> String {
        let n = s.chains.filter { $0.best?.standing == .valid }.count
        return n == 0 ? "\(s.chains.count) paths, none proven yet" : "\(n) of \(s.chains.count) valid"
    }

    private func header(_ s: PathState, _ lead: PathState.Route?) -> some View {
        let c = s.map.chain(chain), routes = s.routes.filter { $0.chain == chain }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(c.map { "\($0.id) \($0.title)" } ?? s.map.title).font(.title3).bold().lineLimit(1)
                HStack(spacing: 8) {
                    if let lead {
                        Pill(text: lead.standing == .valid ? "Valid path" : lead.standing == .open ? "Closest to proven" : "Blocked", color: lead.standing == .open ? .lab : lead.standing.color)
                        Text((chain == nil ? "\(lead.chain): " : "") + lead.summary).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer()
            if routes.count > 1 {
                Picker("Way through", selection: Binding(get: { lead?.id ?? "" }, set: { route = $0; node = nil })) {
                    ForEach(routes) { r in Text(r.nodes.map { short(s.map, $0) }.joined(separator: " → ") + " (\(r.summary))").tag(r.id) }
                }.frame(maxWidth: 260)
            }
            HStack(spacing: 4) {
                Button { zoom = max(0.5, zoom - 0.15) } label: { Image(systemName: "minus.magnifyingglass") }.help("Smaller")
                Button { zoom = min(1.6, zoom + 0.15) } label: { Image(systemName: "plus.magnifyingglass") }.help("Larger")
            }
            let past = model.pastTests(for: s.map)
            if !past.isEmpty {
                Menu("Use a Past Test") {
                    ForEach(Array(past.prefix(15))) { r in Button("\(r.label), \(r.started.formatted(date: .abbreviated, time: .shortened))") { model.check(s.map, against: r) } }
                }.fixedSize().disabled(model.link != .connected).help("Checks the pieces against a recording the box already has. The phone isn't used.")
            }
            Button(chain == nil ? "Test All Pieces" : "Test This Path") { model.prepare(s.map, chain: chain); nav.page = .test }.buttonStyle(.borderedProminent)
                .help("Turns on the pieces the box can test, on the New Test page.")
        }
    }
    private func short(_ m: AttackMap, _ id: String) -> String { m.node(id).map { n in n.number.map { "#\($0)" } ?? (n.kind == .goal ? "goal" : n.name) } ?? id }

    private func listTitle(_ s: PathState, _ lead: PathState.Route?) -> String {
        if let n = s.map.node(node ?? "") { return n.title }
        return lead.map { "What \($0.chain) needs" } ?? "Pieces"
    }
    /// The selected box's pieces, or everything on the highlighted way through, in its order.
    private func listed(_ s: PathState, _ lead: PathState.Route?) -> [AttackMap.Piece] {
        if let node, s.map.node(node)?.kind == .issue { return s.map.pieces(of: node, in: chain) }
        return (lead?.nodes ?? []).flatMap { s.map.pieces(of: $0, in: lead?.chain) }
    }
}

struct PathRow: View {
    let chain: AttackMap.Chain
    let best: PathState.Route?
    var body: some View {
        let standing = best?.standing ?? .open
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: standing.icon).foregroundStyle(standing.color)
                Text("\(chain.id) \(chain.title)").font(.headline).lineLimit(2)
            }
            if let best { Text(best.summary).font(.callout).foregroundStyle(standing.color).lineLimit(2) }
            if !chain.impact.isEmpty { Text("Impact: \(chain.impact)").font(.callout).foregroundStyle(.secondary).lineLimit(1) }
        }.padding(.vertical, 4)
    }
}

struct Legend: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach(Verdict.allCases) { v in Label(v.title, systemImage: v.icon).foregroundStyle(v.color) }
            Spacer()
            Text("Attacker positions are assumed, not tested.").foregroundStyle(.secondary)
        }.font(.callout).lineLimit(1)
    }
}

struct PathGraph: View {
    let state: PathState
    let layout: PathLayout
    let chain: String?
    let lead: PathState.Route?
    @Binding var node: String?

    var body: some View {
        let l = layout, shown = state.routes.filter { chain == nil || $0.chain == chain }, onLead = lead?.edges ?? []
        let inChain = Set(shown.flatMap(\.nodes)), chainEdges = shown.reduce(into: Set<String>()) { $0.formUnion($1.edges) }
        ZStack(alignment: .topLeading) {
            // The highlighted way is drawn last, so nothing crosses over it
            ForEach(l.lines.filter { !onLead.contains($0.id) }) { x in line(x, strong: false).opacity(chainEdges.contains(x.id) ? 0.75 : 0.18) }
            ForEach(l.lines.filter { onLead.contains($0.id) }) { x in line(x, strong: true) }
            ForEach(l.boxes) { b in
                if let n = state.map.node(b.id) {
                    Button { node = node == n.id ? nil : n.id } label: { box(n, lead: lead?.nodes.contains(n.id) ?? false) }
                        .buttonStyle(.plain).opacity(lead?.nodes.contains(n.id) ?? false ? 1 : inChain.contains(n.id) ? 0.8 : 0.3)
                        .position(x: b.x, y: b.y)
                }
            }
        }.frame(width: l.width, height: l.height, alignment: .topLeading)
    }
    private func line(_ x: PathLayout.Line, strong: Bool) -> some View {
        let e = state.map.edges.first { $0.id == x.id }, v = e.flatMap { state.verdict(edge: $0, chain: lead?.chain) }
        let valid = strong && lead?.standing == .valid
        // Leaving an attacker's position nothing is tested, so that arrow follows the path it starts
        let color: Color = valid ? Verdict.validated.color : v?.color ?? .secondary
        let dashed = !valid && (v == .notTested || v == .inconclusive)
        return ZStack {
            if valid { PathLine(points: x.points, head: false).stroke(color.opacity(0.22), style: StrokeStyle(lineWidth: 14, lineCap: .round)) }
            PathLine(points: x.points, head: false).stroke(color, style: StrokeStyle(lineWidth: valid ? 5 : strong ? 3.5 : 1.5, lineCap: .round, dash: dashed ? [strong ? 9 : 5, strong ? 7 : 4] : []))
            PathLine(points: x.points, head: true).stroke(color, style: StrokeStyle(lineWidth: valid ? 4 : strong ? 3 : 1.5, lineCap: .round))
        }
    }
    private func caption(_ n: AttackMap.Node, _ v: Verdict?, _ all: [AttackMap.Piece], _ reached: Bool) -> String {
        guard let v else { return n.kind == .entry ? "Assumed" : reached ? "Reached" : "Not shown" }
        return all.count > 1 ? "\(v.title), \(all.filter { state.verdict($0) == .validated }.count) of \(all.count)" : v.title
    }
    private func box(_ n: AttackMap.Node, lead on: Bool) -> some View {
        let v = n.kind == .issue ? state.verdict(node: n.id, chain: chain) : nil, all = state.map.pieces(of: n.id, in: chain)
        let reached = n.kind == .goal && state.routes.contains { $0.standing == .valid && $0.nodes.last == n.id && (chain == nil || $0.chain == chain) }
        let color: Color = v?.color ?? (reached ? Verdict.validated.color : .secondary)
        return VStack(alignment: .leading, spacing: 5) {
            Text(n.title).font(.callout.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Image(systemName: v?.icon ?? (n.kind == .entry ? "person.fill" : reached ? "flag.fill" : "flag"))
                Text(caption(n, v, all, reached))
            }.font(.caption).foregroundStyle(color).lineLimit(1)
        }
        .padding(9).frame(width: PathLayout.box.width, height: PathLayout.box.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.card))
        .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(node == n.id ? Color.lab : color.opacity(on ? 1 : 0.5), lineWidth: node == n.id ? 3 : on ? 2.5 : 1))
        .contentShape(Rectangle())
    }
}

/// An arrow led through its points, or only its head.
struct PathLine: Shape {
    let points: [PathLayout.Point]
    let head: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard let first = points.first, let end = points.last else { return p }
        if head {
            p.move(to: CGPoint(x: end.x - 9, y: end.y - 6)); p.addLine(to: CGPoint(x: end.x - 1, y: end.y)); p.addLine(to: CGPoint(x: end.x - 9, y: end.y + 6))
            return p
        }
        p.move(to: CGPoint(x: first.x, y: first.y))
        for (a, b) in zip(points, points.dropFirst()) {
            let (c, d) = PathLayout.curve(a, b)
            p.addCurve(to: CGPoint(x: b.x, y: b.y), control1: CGPoint(x: c.x, y: c.y), control2: CGPoint(x: d.x, y: d.y))
        }
        return p
    }
}

struct PieceList: View {
    let state: PathState
    let title: String
    let pieces: [AttackMap.Piece]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                if pieces.isEmpty { Text("Choose a weakness in the graph, or a path on the left.").foregroundStyle(.secondary) }
                ForEach(pieces) { p in PieceRow(state: state, piece: p); if p.id != pieces.last?.id { Divider() } }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Color.card)
    }
}

struct PieceRow: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    let state: PathState
    let piece: AttackMap.Piece
    @State private var open = false
    @State private var deciding: Verdict?
    @State private var why = ""

    var body: some View {
        let v = state.verdict(piece), r = state.results[piece.id]
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(v.title, systemImage: v.icon).font(.callout).foregroundStyle(v.color).frame(width: 128, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(piece.title).fontWeight(.medium)
                    Text(piece.isHandOff ? "Hand-off" : "Weakness").font(.callout).foregroundStyle(.secondary)
                }
                Text(r?.reason ?? next).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                if let r {
                    HStack(spacing: 10) {
                        ForEach(r.evidence, id: \.self) { Text($0).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary) }
                        if let id = r.run, let run = model.runs.first(where: { $0.id == id }) { Button("Open Test") { nav.run = run.id; nav.page = .results }.controlSize(.small) }
                        else if let from = r.from { Text("Imported. \(from)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                DisclosureGroup("Details", isExpanded: $open) { details.padding(.top, 6) }.font(.callout)
            }
            Spacer(minLength: 0)
        }
        .sheet(item: $deciding) { v in decide(v) }
    }
    private var next: String {
        guard let c = piece.finding.check else { return "The box has no check that can show this. You can decide it yourself from the code." }
        if let m = c.missing(model.features) { return model.link == .connected ? "Can't be tested yet: needs \(m)." : "Connect to a box to test this." }
        return "Not tested yet. " + c.method
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !piece.condition.isEmpty { fact(piece.isHandOff ? "To verify" : "Weakness", piece.condition) }
            if !piece.possibleIf.isEmpty { fact("Possible if", piece.possibleIf) }
            if !piece.holdsIf.isEmpty { fact("Control holds if", piece.holdsIf) }
            if !piece.source.isEmpty { fact("The report's evidence", piece.source) }
            if !piece.claim.isEmpty { fact("The report says", piece.claim) }
            HStack(spacing: 12) {
                Menu("Check: \(piece.finding.checkTitle.isEmpty ? "none" : piece.finding.checkTitle)") {
                    ForEach(Check.allCases.filter { $0 != .appFact }) { c in Button(c.title) { change { $0.choose(c, for: piece.id) } } }
                    Divider()
                    Button("None") { change { $0.choose(nil, for: piece.id) } }
                }.fixedSize()
                if piece.isHandOff {
                    Menu("Belongs to: \(state.map.node(piece.node)?.title ?? "")") {
                        ForEach(state.map.chain(piece.chain)?.issues ?? [], id: \.self) { id in Button(state.map.node(id)?.title ?? id) { change { $0.move(piece.id, to: id) } } }
                    }.fixedSize()
                }
                Menu("Decide Myself") {
                    ForEach([Verdict.validated, .notReproduced, .inconclusive]) { v in Button(v.title + "…") { why = state.map.manual[piece.id]?.note ?? ""; deciding = v } }
                    if state.map.manual[piece.id] != nil { Divider(); Button("Use the Test's Result") { change { $0.manual[piece.id] = nil } } }
                }.fixedSize()
            }.controlSize(.small)
        }
    }
    private func fact(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(k).foregroundStyle(.secondary); Text(v).textSelection(.enabled) }
    }
    private func change(_ f: (inout AttackMap) -> Void) { var m = state.map; f(&m); model.save(m) }
    private func decide(_ v: Verdict) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mark as \(v.title.lowercased())").font(.title3).bold()
            Text(piece.title)
            TextField("How you know", text: $why, prompt: Text("Such as the class and line that show it"), axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
            Text("It's shown as decided by you, and counts in place of test results.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { deciding = nil }.keyboardShortcut(.cancelAction)
                Button("Save") { change { $0.manual[piece.id] = .init(verdict: v, note: why) }; deciding = nil }.keyboardShortcut(.defaultAction).disabled(why.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.padding(20).frame(width: 440)
    }
}
