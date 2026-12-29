import SwiftUI
import LabKit

struct ResultsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @State private var filter = RunFilter()
    @State private var byFinding = false
    @State private var selected: UUID?

    private var runs: [RunRecord] { model.runs.filter(filter.matches) }
    struct Hit: Identifiable { let run: RunRecord; let outcome: Outcome; var id: String { run.id.uuidString + outcome.id } }
    private var hits: [Hit] {
        runs.flatMap { r in r.outcomes.filter { filter.verdict == nil || $0.verdict == filter.verdict }.map { Hit(run: r, outcome: $0) } }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("", selection: $byFinding) { Text("Sessions").tag(false); Text("Findings").tag(true) }.pickerStyle(.segmented).labelsHidden()
                    TextField("Search", text: $filter.text)
                    HStack {
                        Picker("App", selection: $filter.app) {
                            Text("All apps").tag(String?.none)
                            ForEach(Array(Set(model.runs.map(\.app))).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag(String?.some($0)) }
                        }.labelsHidden()
                        Picker("Type", selection: $filter.kind) {
                            Text("All types").tag(RunRecord.Kind?.none)
                            ForEach(RunRecord.Kind.allCases, id: \.self) { Text($0.title).tag(RunRecord.Kind?.some($0)) }
                        }.labelsHidden()
                        Picker("Outcome", selection: $filter.verdict) {
                            Text("Any outcome").tag(Verdict?.none)
                            ForEach(Verdict.allCases) { Text($0.title).tag(Verdict?.some($0)) }
                        }.labelsHidden()
                    }.controlSize(.small)
                }.padding(10)
                Divider()
                if byFinding { findingList } else { sessionList }
            }.frame(minWidth: 320, idealWidth: 380, maxWidth: 520, maxHeight: .infinity)
            Group {
                if let r = model.runs.first(where: { $0.id == selected }) { RunDetail(run: r).id(r.id) }
                else { ContentUnavailableView(model.runs.isEmpty ? "No tests yet" : "Choose a session", systemImage: "folder") }
            }.frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }.navigationTitle("Results")
        .onAppear { if let r = nav.run, model.runs.contains(where: { $0.id == r }) { selected = r } }
    }
    private var sessionList: some View {
        List(runs, selection: $selected) { r in
            VStack(alignment: .leading, spacing: 3) {
                Text(r.label).font(.headline).lineLimit(1)
                Text("\(r.kind.title) · \(r.phone) · \(r.driver)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Text(r.started.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary)
                switch r.ending {
                case .finished: EmptyView()
                case .early: Text("Ended early, capture saved").font(.callout).foregroundStyle(.secondary)
                case .failed: Text("Failed").font(.callout).foregroundStyle(.orange)
                }
            }.padding(.vertical, 3).tag(r.id)
                .contextMenu {
                    Button("Run Again") { Task { if let l = await model.rerun(r) { nav.run = l.id; nav.page = .running } } }.disabled(model.rerunBlocked(r) != nil)
                    if r.kind == .capture { Button("Change Settings First…") { Task { await model.edit(r); nav.page = .test } } }
                }
        }
    }
    private var findingList: some View {
        List {
            ForEach(Dictionary(grouping: hits, by: { $0.run.app }).sorted { $0.key < $1.key }, id: \.key) { app, list in
                Section(app.isEmpty ? "No app given" : app) {
                    ForEach(list) { h in
                        Button { selected = h.run.id } label: { OutcomeRow(outcome: h.outcome).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct OutcomeRow: View {
    let outcome: Outcome
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Pill(text: outcome.verdict.title, color: outcome.verdict.color).frame(width: 118, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(outcome.finding.title).lineLimit(2)
                if let l = outcome.finding.locations.first { Text(l).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head) }
                Text(outcome.reason).font(.callout).foregroundStyle(.secondary)
                ForEach(outcome.evidence, id: \.self) { Text($0).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
    }
}

struct RunDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    enum Tab: String, CaseIterable { case summary = "Summary", findings = "Findings", session = "Session", files = "Files" }
    let run: RunRecord
    @State private var tab: Tab = .summary
    @State private var transcript: [TranscriptItem] = []
    @State private var files: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.label).font(.title2).bold().lineLimit(1)
                    Text([run.app, run.phone, run.driver, run.started.formatted(date: .abbreviated, time: .shortened)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if run.kind == .capture { Button("Change Settings First…") { Task { await model.edit(run); nav.page = .test } } }
                Button { again() } label: { Label("Run Again", systemImage: "arrow.clockwise") }
                    .buttonStyle(.borderedProminent).disabled(blocked != nil)
                    .help(blocked ?? "Runs the same test again on \(run.phone). This session stays.")
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.folder(run)]) }
            }.padding([.horizontal, .top])
            if let blocked { Text("Can't run again now. \(blocked)").font(.callout).foregroundStyle(.secondary).padding(.horizontal).padding(.top, 4) }
            Picker("", selection: $tab) {
                ForEach(Tab.allCases.filter { $0 != .findings || !run.outcomes.isEmpty }, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding()
            Divider()
            switch tab {
            case .summary:
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let t = run.took { Text(t).font(.callout).foregroundStyle(.secondary) }
                        if let p = run.problemText {
                            if run.ending == .early { Label("Ended early. \(p) What was captured up to then is saved.", systemImage: "info.circle").foregroundStyle(.secondary) }
                            else { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                        }
                        MarkdownView(run.summary)
                        if !run.summary.isEmpty {
                            Button("Copy Summary") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(run.summary, forType: .string) }.controlSize(.small)
                        }
                    }.padding().frame(maxWidth: .infinity, alignment: .leading)
                }
            case .findings:
                ScrollView { LazyVStack(alignment: .leading, spacing: 14) { ForEach(run.outcomes) { OutcomeRow(outcome: $0) } }.padding().frame(maxWidth: .infinity, alignment: .leading) }
            case .session: TranscriptView(items: transcript, writing: nil)
            case .files:
                List(files, id: \.self) { u in
                    HStack {
                        Text(u.path.replacingOccurrences(of: model.store.files(run).standardizedFileURL.path + "/", with: "")).lineLimit(1)
                        Spacer()
                        Button("Open") { NSWorkspace.shared.open(u) }
                    }
                }
            }
        }
        .task {
            let (store, run) = (model.store, run)
            (transcript, files) = await offMain { (store.transcript(run), store.fileList(run)) }
        }
    }
    private var blocked: String? { model.rerunBlocked(run) }
    private func again() { Task { if let l = await model.rerun(run) { nav.run = l.id; nav.page = .running } } }
}
