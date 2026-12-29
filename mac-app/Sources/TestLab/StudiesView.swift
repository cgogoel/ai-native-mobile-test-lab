import SwiftUI
import UniformTypeIdentifiers
import LabKit

/// Compares models, and what they're given, at writing attack paths.
struct StudiesView: View {
    @Environment(AppModel.self) private var model
    @State private var shown: UUID?
    private var study: Study? { model.study(shown) ?? model.studies.first }

    var body: some View {
        Group {
            if model.studies.isEmpty {
                VStack(spacing: 14) {
                    ContentUnavailableView("No studies yet", systemImage: "chart.bar.xaxis", description: Text("A study gives several models the same task with different inputs, several times each, and compares what they find with what it took."))
                    Button("New Study") { new() }.buttonStyle(.borderedProminent)
                }.padding(.bottom, 40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        List(selection: Binding<UUID?>(get: { study?.id }, set: { shown = $0 })) {
                            ForEach(model.studies) { s in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.name).font(.headline).lineLimit(1)
                                    Text(s.isStarted ? "\(s.trials.filter(\.isDone).count) of \(s.trials.count) runs" : "Being set up").font(.callout).foregroundStyle(.secondary)
                                }.padding(.vertical, 4).tag(s.id)
                            }
                        }
                        Divider()
                        HStack { Button("New") { new() }; if let s = study { Button("Duplicate") { copy(s) }.help("The same setup without its runs") }; Spacer() }.controlSize(.small).padding(10)
                    }.frame(minWidth: 200, idealWidth: 230, maxWidth: 300, maxHeight: .infinity)
                    if let s = study { StudyDetail(study: s).id(s.id).frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
        }.navigationTitle("Studies")
    }
    private func new() {
        var s = Study(name: "New study"); s.contexts = [.init(name: "App only", withApp: true)]
        model.save(s); shown = s.id
    }
    private func copy(_ s: Study) { Task { if let id = await model.duplicate(s) { shown = id } } }
}

struct StudyDetail: View {
    enum Part: String, CaseIterable { case setup = "Setup", judge = "Judge", results = "Results" }
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let study: Study
    @State private var part: Part = .setup
    @State private var removing = false
    private var running: Job? { model.jobs.first { $0.state == .running && $0.title == "Study: \(study.name)" } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $part) { ForEach(Part.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if let m = study.missing { Text(m).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                if let j = running { ProgressView().controlSize(.small); Text(j.detail).font(.callout).lineLimit(1); Button("Output") { openWindow(id: "job", value: j.id) }; Button("Stop") { j.stop() } }
                else {
                    Button("Remove…") { removing = true }
                    Button(study.isStarted ? "Continue" : "Start") { if let j = model.run(study.id) { openWindow(id: "job", value: j.id) } }.buttonStyle(.borderedProminent)
                        .disabled(study.missing != nil || model.link != .connected || study.isStarted && study.trials.allSatisfy(\.isDone))
                }
            }.padding(14)
            Divider()
            switch part {
            case .setup: StudySetup(study: study)
            case .judge: JudgeView(study: study)
            case .results: StudyResults(study: study)
            }
        }
        .background(Color.page)
        .onAppear { if study.isStarted { part = .results } }
        .confirmationDialog("Remove \(study.name)?", isPresented: $removing) {
            Button("Remove", role: .destructive) { model.remove(study) }
        } message: { Text("Its runs and its copies of the files are removed too.") }
    }
}

struct StudySetup: View {
    @Environment(AppModel.self) private var model
    let study: Study
    private enum Choosing: Equatable { case app, key, files(UUID) }
    @State private var choosing: Choosing?
    private func set(_ change: (inout Study) -> Void) { var s = study; change(&s); model.save(s) }
    private func bind<V>(_ k: WritableKeyPath<Study, V>) -> Binding<V> { Binding(get: { study[keyPath: k] }, set: { v in set { $0[keyPath: k] = v } }) }

    var body: some View {
        Form {
            if study.isStarted { Text("Runs have been made, so the setup can't change. Use Duplicate for another version.").foregroundStyle(.secondary) }
            Section("Study") {
                TextField("Name", text: bind(\.name))
                HStack { Text("App file"); Spacer(); Text(study.appName ?? "None").foregroundStyle(.secondary).lineLimit(1); Button("Choose…") { choosing = .app } }
                TextField("App ID", text: bind(\.appID), prompt: Text("com.example.app"))
                Stepper("Rounds: \(study.rounds)", value: bind(\.rounds), in: 1...30)
                Text("\(study.contexts.count) inputs × \(study.models.count) models × \(study.rounds) rounds = \(study.contexts.count * study.models.count * study.rounds) runs. Each round has every combination once, in a random order. With fewer than 5 rounds, small differences mean little.").font(.callout).foregroundStyle(.secondary)
            }.disabled(study.isStarted)
            Section("What the models are given") {
                ForEach(study.contexts) { c in ContextRow(study: study, context: c) { choosing = .files(c.id) } }
                Button("Add an Input") { set { $0.contexts.append(.init(name: "Input \($0.contexts.count + 1)")) } }
                Text("Models see the files as file-1, file-2 and so on, without their names or this input's name.").font(.callout).foregroundStyle(.secondary)
            }.disabled(study.isStarted)
            Section("Models") {
                ForEach(study.models) { m in ModelRow(study: study, item: m) }
                Menu("Add a Model") {
                    ForEach(model.drivers) { d in
                        if d.kind == .claude { ForEach(model.claudeChoices.filter { !$0.isEmpty }, id: \.self) { n in Button("Claude \(ClaudeModel.title(n))") { set { $0.models.append(.init(driver: d.id, model: n, label: ClaudeModel.title(n))) } } } }
                        else { Button(d.model.isEmpty ? d.name : "\(d.name): \(d.model)") { set { $0.models.append(.init(driver: d.id, model: d.model, label: d.model.isEmpty ? d.name : d.model)) } } }
                    }
                }.fixedSize()
                Text("Runs whose model isn't loaded are passed over. Load it, then press Continue. For a second model from the same server, add that server again on the Status page with the other model chosen.").font(.callout).foregroundStyle(.secondary)
            }.disabled(study.isStarted)
            Section("Task") {
                SkillPicker(skill: Binding(get: { study.skill }, set: { v in set { $0.skill = v } }), forPaths: true)
                TextField("Prompt", text: bind(\.prompt), prompt: Text("Added to the skill, or used instead of one"), axis: .vertical).lineLimit(2...6)
                Text("The skill is copied into the study as it is now. Every model gets the same one, so keep it free of any scanner's name or rules.").font(.callout).foregroundStyle(.secondary)
            }.disabled(study.isStarted)
            Section("Answer key") {
                HStack {
                    Text(study.key.map { "\($0.routes.filter(\.works).count) routes that work, \($0.routes.filter { !$0.works }.count) that don't, \($0.weaknesses.count) weaknesses" } ?? "None. Routes are added as you judge.").foregroundStyle(.secondary)
                    Spacer(); Button("Load…") { choosing = .key }
                }
                Text("Never shown to a model. Without one, compare models with each other: what none of them found stays unknown.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }), allowedContentTypes: [.data], allowsMultipleSelection: true) { r in
            guard case .success(let u) = r, let first = u.first, let what = choosing else { return }
            switch what {
            case .app: model.setApp(first, for: study.id)
            case .key: model.loadKey(first, for: study.id)
            case .files(let c): Task { await model.addFiles(u, to: c, in: study.id) }
            }
            choosing = nil
        }
    }
}

struct ContextRow: View {
    @Environment(AppModel.self) private var model
    let study: Study
    let context: Study.Context
    let add: () -> Void
    private func set(_ change: (inout Study.Context) -> Void) { var s = study; if let i = s.contexts.firstIndex(where: { $0.id == context.id }) { change(&s.contexts[i]); model.save(s) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: Binding(get: { context.name }, set: { v in set { $0.name = v } })).labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                Toggle("The app itself", isOn: Binding(get: { context.withApp }, set: { v in set { $0.withApp = v } }))
                Spacer()
                Button("Add Files…", action: add)
                Button("Remove") { var s = study; s.contexts.removeAll { $0.id == context.id }; model.save(s) }
            }
            ForEach(context.files) { f in
                HStack { Image(systemName: "doc.text"); Text(f.name).lineLimit(1); Text(f.kind).foregroundStyle(.secondary).lineLimit(1); Spacer(); Button("Remove") { set { $0.files.removeAll { $0.id == f.id } } } }.font(.callout).controlSize(.small)
            }
            if !context.files.isEmpty {
                HStack {
                    Text("Getting these files cost").foregroundStyle(.secondary)
                    TextField("$", value: Binding(get: { context.dollars }, set: { v in set { $0.dollars = max(0, v) } }), format: .number).labelsHidden().frame(width: 70).disabled(context.unpriced == true); Text("dollars and").foregroundStyle(.secondary)
                    TextField("min", value: Binding(get: { context.minutes }, set: { v in set { $0.minutes = max(0, v) } }), format: .number).labelsHidden().frame(width: 60); Text("minutes for this app").foregroundStyle(.secondary)
                    Spacer()
                    Toggle("Paid, price left out", isOn: Binding(get: { context.unpriced == true }, set: { v in set { $0.unpriced = v ? true : nil; if v { $0.dollars = 0 } } })).help("Results then show a dash for the price with the scan, not a total that looks free.")
                }.font(.callout)
            }
        }.padding(.vertical, 4)
    }
}

struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let study: Study
    let item: Study.Model
    private func set(_ change: (inout Study.Model) -> Void) { var s = study; if let i = s.models.firstIndex(where: { $0.id == item.id }) { change(&s.models[i]); model.save(s) } }
    var body: some View {
        HStack {
            TextField("Label", text: Binding(get: { item.label }, set: { v in set { $0.label = v } })).labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            if item.driver == Driver.claude.id {
                Picker("Effort", selection: Binding(get: { item.effort }, set: { v in set { $0.effort = v } })) { Text("Default").tag(""); ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) } }.fixedSize()
            } else {
                Text("Dollars an hour").foregroundStyle(.secondary)
                TextField("$", value: Binding(get: { item.dollarsPerHour }, set: { v in set { $0.dollarsPerHour = max(0, v) } }), format: .number).labelsHidden().frame(width: 70).help("Power, or what a machine like yours would cost to rent. Leave 0 to leave cost out.")
            }
            Spacer()
            Button("Remove") { var s = study; s.models.removeAll { $0.id == item.id }; model.save(s) }
        }
    }
}

/// One path at a time, without saying which model wrote it or from what.
struct JudgeView: View {
    @Environment(AppModel.self) private var model
    let study: Study
    @State private var choice = ""
    @State private var name = ""
    @State private var history: [(UUID, String)] = []

    var body: some View {
        let left = model.toJudge(study)
        if let now = left.first, let t = study.trials.first(where: { $0.id == now.trial }), let m = t.map, let c = m.chain(now.chain) {
            let guess = suggestion(m, c)
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text("\(left.count) paths to judge").font(.headline); Spacer(); if let h = history.last { Button("Undo Last") { model.rule(study.id, trial: h.0, chain: h.1, nil); history.removeLast() } } }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(c.title).font(.title3).bold()
                        ForEach(Array(m.routes(c).enumerated()), id: \.offset) { r in Text(r.element.compactMap { m.node($0)?.name }.joined(separator: " → ")).textSelection(.enabled) }
                        ForEach(m.pieces(in: c)) { p in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.title).bold(); if !p.condition.isEmpty { Text(p.condition) }
                                if !p.source.isEmpty { Text(p.source).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary) }
                                if p.finding.detail.contains("None of the places") { Problem("Its evidence isn't in what the model was given.") }
                            }.textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }.background(RoundedRectangle(cornerRadius: 10).fill(Color.card))
                HStack {
                    Picker("This is", selection: $choice) {
                        Text("Choose").tag("")
                        ForEach(study.key?.routes ?? []) { r in Text("\(r.name) (\(r.works ? "works" : "doesn't work"))").tag(r.id) }
                        Text("Not a way through the app at all").tag("\u{1}wrong")
                    }.frame(maxWidth: 460)
                    if let guess { Button("Looks like: \(guess.name)") { choice = guess.id } }
                    Spacer()
                    Button("Next") { decide(now) }.buttonStyle(.borderedProminent).disabled(choice.isEmpty)
                }
                HStack {
                    TextField("Or a route that isn't listed", text: $name, prompt: Text("Name a route that isn't listed")).textFieldStyle(.roundedBorder)
                    Button("Add: It Works") { add(true, now) }.disabled(name.isEmpty); Button("Add: It Doesn't") { add(false, now) }.disabled(name.isEmpty)
                }
                Text("Which model wrote a path, and what it was given, stay hidden here. A route you add counts for every model. Say it works only after testing it on a phone, or from the source.").font(.callout).foregroundStyle(.secondary)
            }.padding(16)
        } else {
            ContentUnavailableView(study.isStarted ? "Every path is judged" : "Nothing to judge yet", systemImage: "checkmark.seal", description: Text("Paths from finished runs show here in a mixed order."))
        }
    }
    private func suggestion(_ m: AttackMap, _ c: AttackMap.Chain) -> AnswerKey.Route? { study.key.flatMap { k in k.suggest(c, in: m).flatMap { id in k.routes.first { $0.id == id } } } }
    private func decide(_ n: (trial: UUID, chain: String)) {
        model.rule(study.id, trial: n.trial, chain: n.chain, choice == "\u{1}wrong" ? .wrong : .route(choice)); history.append((n.trial, n.chain)); choice = ""
    }
    private func add(_ works: Bool, _ n: (trial: UUID, chain: String)) {
        if let id = model.addRoute(study.id, name: name, works: works) { model.rule(study.id, trial: n.trial, chain: n.chain, .route(id)); history.append((n.trial, n.chain)); name = "" }
    }
}

struct StudyResults: View {
    @Environment(AppModel.self) private var model
    let study: Study
    private var works: Int { study.key?.routes.filter(\.works).count ?? 0 }

    var body: some View {
        let t = Tally.all(study), left = model.toJudge(study).count
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    if left > 0 { Problem("\(left) paths aren't judged yet. Until then, matches with the key are a guess.") }
                    if study.key?.routes.contains(where: { $0.pooled == true }) == true { Text("Some routes came from the models' own answers, so coverage is of what's known, not of all there is.").font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Export Table") { model.exportStudy(study) }.disabled(t.isEmpty)
                }
                if t.isEmpty { ContentUnavailableView("No runs yet", systemImage: "chart.bar.xaxis") } else {
                    grid("Coverage", ["Input", "Model", "Runs", "Routes found", "Range", "In any run", "False routes", "Right", "Weaknesses", "Not in input"], t.map { x in
                        [x.context, x.model, x.failed > 0 ? "\(x.runs) (\(x.failed) failed)" : "\(x.runs)", String(format: "%.1f of %d", x.found, works), String(format: "%.1f to %.1f", x.low, x.high), "\(x.ever)", String(format: "%.1f", x.decoys), x.precision.map { "\(Int(($0 * 100).rounded()))%" } ?? "–", String(format: "%.1f", x.weaknesses) + (study.key.map { " of \($0.weaknesses.count)" } ?? ""), String(format: "%.1f", x.unseen)] })
                    grid("Cost of a run", ["Input", "Model", "Scan findings", "Minutes", "Tokens read", "Tokens written", "Dollars"], t.map { x in [x.context, x.model, x.findings == 0 ? "–" : "\(x.findings)", String(format: "%.1f", x.minutes), num(x.read), num(x.written), usd(x.dollars)] })
                    grid("Cost of each working route found", ["Input", "Model", "Tokens", "Minutes", "Dollars", "Minutes with scan", "Dollars with scan"], t.map { x in [x.context, x.model, num(x.tokensPer), x.minutesPer.map { String(format: "%.1f", $0) } ?? "none found", usd(x.dollarsPer), x.allMinutesPer.map { String(format: "%.1f", $0) } ?? "–", usd(x.allDollarsPer)] })
                    Text("Range is where the average would fall in 95 of 100 repeats. If two ranges overlap a lot, the runs don't show a difference. Runs without a usable answer count as finding nothing, and their cost counts. A dash under Dollars with scan means the scan's price was left out. Dollars are list prices, not what a subscription is billed. Minutes compare models only on the same kind of machine: a local model runs on your Mac, Claude doesn't.").font(.callout).foregroundStyle(.secondary)
                }
            }.padding(18)
        }
    }
    private func num(_ v: Double?) -> String { v.map { $0 >= 10_000 ? "\(Int($0 / 1000))k" : "\(Int($0))" } ?? "–" }
    private func usd(_ v: Double?) -> String { v.map { String(format: "$%.2f", $0) } ?? "–" }
    private func grid(_ title: String, _ head: [String], _ rows: [[String]]) -> some View {
        Card(title) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                GridRow { ForEach(head, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) } }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { r in GridRow { ForEach(Array(r.element.enumerated()), id: \.offset) { c in Text(c.element).monospacedDigit().lineLimit(1) } } }
            }
        }
    }
}
