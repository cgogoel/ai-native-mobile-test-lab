import SwiftUI
import UniformTypeIdentifiers
import LabKit

private let reportTypes: [UTType] = [.json, .commaSeparatedText, UTType(filenameExtension: "sarif") ?? .data, .data]

struct FindingsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let driver: Driver?
    @State private var importing = false
    @State private var selected: String?
    @State private var asking = false

    private var bench: Workbench { model.bench }
    private var reading: Job? { model.jobs.first { $0.state == .running && !$0.hasWindow } }
    private var sorting: Job? { model.jobs.first { $0.state == .running && $0.hasWindow } }

    var body: some View {
        VStack(spacing: 0) {
            if bench.findings.isEmpty { empty } else {
                header.padding(.horizontal, 16).padding(.vertical, 12)
                if let j = sorting { sortStrip(j) }
                FilterBar().padding(.horizontal, 16).padding(.bottom, 10)
                Divider()
                table
                Divider()
                bulk.padding(.horizontal, 16).padding(.vertical, 8)
                Divider()
                FindingDetail(finding: bench.findings.first { $0.id == selected }).frame(height: 150)
            }
        }
        .background(Color.page)
        .fileImporter(isPresented: $importing, allowedContentTypes: reportTypes, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, !urls.isEmpty { model.readReports(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.readReports(urls); return true
        }
        .sheet(isPresented: $asking) { SortSheet(driver: driver) }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            ContentUnavailableView("Import a scanner report", systemImage: "doc.text.magnifyingglass",
                                   description: Text("SARIF, MobSF, or another tool's JSON or CSV. You choose which tools and issue types to bring in."))
            if let j = reading { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(j.title + "…"); Button("Stop") { j.stop() } } }
            else { Button("Choose Files…") { importing = true }.buttonStyle(.borderedProminent) }
            RuleListMenu()
        }.padding(.bottom, 40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var header: some View {
        HStack(spacing: 10) {
            Text("\(bench.findings.count) findings").font(.title3).bold()
            Pill(text: "\(bench.on.count) on", color: .lab)
            if let j = reading { ProgressView().controlSize(.small); Text(j.title).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            Button("Import…") { importing = true }.disabled(reading != nil)
            Button("Sort with AI…") { asking = true }.disabled(sorting != nil)
            RuleListMenu()
            Button("Clear") { bench.clear(); selected = nil }.disabled(sorting != nil)
        }
    }
    private func sortStrip(_ j: Job) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: j.progress ?? 0).frame(width: 140)
            Text(j.detail.isEmpty ? j.title : j.detail).font(.callout).lineLimit(1)
            Spacer()
            Button("Show Output") { openWindow(id: "job", value: j.id) }
            Button("Stop") { j.stop() }
        }
        .controlSize(.small).padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.lab.opacity(0.1)))
        .padding(.horizontal, 16).padding(.bottom, 10)
    }
    private var table: some View {
        @Bindable var bench = model.bench
        return Table(bench.shown, selection: $selected, sortOrder: $bench.order) {
            TableColumn("On") { (f: Finding) in
                Toggle("", isOn: Binding(get: { bench.on.contains(f.id) }, set: { bench.set(f.id, $0) })).labelsHidden()
            }.width(28)
            TableColumn("Finding", value: \Finding.title) { (f: Finding) in Text(f.title).lineLimit(1) }.width(min: 180, ideal: 300)
            TableColumn("Severity", value: \Finding.severity) { (f: Finding) in Pill(text: f.severity.title, color: f.severity.color) }.width(74)
            TableColumn("Tool", value: \Finding.source) { (f: Finding) in Text(f.source).lineLimit(1) }.width(min: 60, ideal: 90)
            TableColumn("Can test") { (f: Finding) in
                Text(bench.readiness(f)).lineLimit(1).foregroundStyle(bench.readiness(f) == "Now" ? Color.green : Color.secondary)
            }.width(min: 80, ideal: 120)
            TableColumn("Check") { (f: Finding) in Text(f.checkTitle).lineLimit(1).foregroundStyle(.secondary) }.width(min: 90, ideal: 160)
            TableColumn("Location") { (f: Finding) in Text(f.locations.first ?? "").lineLimit(1).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var bulk: some View {
        HStack(spacing: 10) {
            Text(bench.shown.count == bench.findings.count ? "All \(bench.shown.count) shown, \(bench.shownOn) on" : "\(bench.shown.count) shown by this filter, \(bench.shownOn) on")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button("Turn On Shown") { bench.setShown(true) }.disabled(bench.shownOn == bench.shown.count)
            Button("Turn Off Shown") { bench.setShown(false) }.disabled(bench.shownOn == 0)
        }.controlSize(.small)
    }
}

/// A file that says which check each of your scanner's rules gets.
struct RuleListMenu: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    var body: some View {
        Menu(model.rules.map { "Rules: \($0.name)" } ?? "Rules") {
            if let r = model.rules { Text("\(r.rules.count) rules matched by name") } else { Text("Matching by each finding's words") }
            Button(model.rules == nil ? "Load Rule List…" : "Load Another…") { choosing = true }
            if model.rules != nil { Button("Remove") { model.removeRules() } }
        }
        .fixedSize()
        .help("A file that says which check each of your scanner's rules gets")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { r in
            if case .success(let u) = r { model.loadRules(u) }
        }
    }
}

struct FilterBar: View {
    @Environment(AppModel.self) private var model
    @State private var filtering = false
    var body: some View {
        @Bindable var bench = model.bench
        HStack(spacing: 8) {
            TextField("Search", text: $bench.text, prompt: Text("Search findings")).textFieldStyle(.roundedBorder).frame(width: 190)
            Button { filtering = true } label: { Label("Filter", systemImage: "line.3.horizontal.decrease.circle") }.fixedSize()
                .popover(isPresented: $filtering) { FilterList(on: bench).frame(width: 290, height: 460) }
            FilterChips(on: bench)
            if !bench.picked.isEmpty || !bench.text.isEmpty { Button("Reset") { bench.clearFilters() }.controlSize(.small) }
        }
    }
}

/// The filters in use, each one click away from being removed.
struct FilterChips<F: Filterable>: View {
    let on: F
    private struct Chip: Identifiable { let facet: String, value: String; var id: String { facet + "\u{1}" + value } }
    private var chips: [Chip] { on.picked.sorted { $0.key < $1.key }.flatMap { k, v in v.sorted().map { Chip(facet: k, value: $0) } } }
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(chips) { c in
                    Button { on.pick(c.facet, c.value, false) } label: {
                        HStack(spacing: 4) { Text("\(c.facet): \(c.value)").lineLimit(1); Image(systemName: "xmark") }.font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 6).fill(Color.lab.opacity(0.15)))
                    }.buttonStyle(.plain)
                }
            }
        }.scrollIndicators(.hidden).frame(height: 26)
    }
}

/// Every field of the report that's worth filtering by, with how many findings each value has.
struct FilterList<F: Filterable>: View {
    let on: F
    @State private var open: Set<String> = ["Severity", "Category", "Can test"]
    @State private var long: Set<String> = []
    private let some = 10

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Filters").font(.headline)
                    Spacer()
                    if !on.picked.isEmpty { Button("Reset") { on.clearFilters() }.controlSize(.small) }
                }
                ForEach(on.facets) { f in
                    DisclosureGroup(isExpanded: Binding(get: { open.contains(f.name) }, set: { _ in toggle(f.name) })) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(shown(f), id: \.value) { v in row(f, v.value, v.count) }
                            if f.values.count > some, !long.contains(f.name) { Button("Show all \(f.values.count)") { long.insert(f.name) }.buttonStyle(.link).font(.callout) }
                        }.padding(.top, 5).padding(.leading, 4)
                    } label: {
                        HStack { Text(f.name).bold(); if let n = on.picked[f.name]?.count { Pill(text: "\(n)", color: .lab) }; Spacer() }
                            .contentShape(Rectangle()).onTapGesture { toggle(f.name) }
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func toggle(_ name: String) { if open.contains(name) { open.remove(name) } else { open.insert(name) } }
    private func shown(_ f: Facet) -> [(value: String, count: Int)] {
        long.contains(f.name) ? f.values : f.values.enumerated().filter { $0.offset < some || on.isPicked(f.name, $0.element.value) }.map(\.element)
    }
    private func row(_ f: Facet, _ value: String, _ count: Int) -> some View {
        Toggle(isOn: Binding(get: { on.isPicked(f.name, value) }, set: { on.pick(f.name, value, $0) })) {
            HStack(spacing: 6) {
                Text(value).lineLimit(1).help(value)
                Spacer(minLength: 4)
                Text("\(count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }.frame(maxWidth: .infinity)
        }.foregroundStyle(count == 0 ? Color.secondary : Color.primary)
    }
}

struct FindingDetail: View {
    @Environment(AppModel.self) private var model
    let finding: Finding?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let f = finding {
                    Text(f.title).bold().textSelection(.enabled)
                    Text(check(f)).font(.callout).foregroundStyle(.secondary)
                    if let n = f.note { Label(n, systemImage: "sparkles").font(.callout) }
                    if !f.locations.isEmpty { Text(f.locations.prefix(8).joined(separator: "\n")).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                    if let c = f.code { Text(c).font(.system(.caption, design: .monospaced)).lineLimit(12).textSelection(.enabled) }
                    Text(f.detail).font(.callout).textSelection(.enabled)
                } else { Text("Select a finding to see its details.").foregroundStyle(.secondary) }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func check(_ f: Finding) -> String {
        guard let c = f.check else {
            switch f.ruled {
            case .nothing: return "Your rule list says there's nothing to test: it isn't a flaw by itself."
            case .later: return "Your rule list names a check this version doesn't have yet."
            default: return "No matching check. A person needs to look at this one."
            }
        }
        if let m = c.missing(model.features) { return "\(f.checkTitle). Not possible yet: the box needs \(m)." }
        return "\(f.checkTitle). \(f.fact?.method ?? c.method)"
    }
}

/// What's in the report, before any of it is added: filter it, then pick issue types.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    let choice: ImportChoice
    @State private var driverID: UUID?
    @State private var notes = ""
    private var report: PendingImport { choice.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            Divider()
            HStack(spacing: 0) { FilterList(on: choice).frame(width: 270); Divider(); typeList }
            Divider()
            footer
        }
        .frame(width: 1120, height: 720)
        .onAppear { driverID = model.draftDriver ?? readyDrivers(model).first?.id }
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Choose what to bring in").font(.title2).bold()
            Text("\(report.findings.count) findings of \(report.types.count) types, from \(report.reports.map(\.name).joined(separator: ", "))").foregroundStyle(.secondary).lineLimit(2)
            ForEach(report.problems, id: \.self) { Problem($0) }
        }.padding(20)
    }
    private var typeList: some View {
        @Bindable var choice = choice
        return VStack(spacing: 0) {
            HStack {
                TextField("Search", text: $choice.text, prompt: Text("Search issue types")).textFieldStyle(.roundedBorder).frame(width: 200)
                FilterChips(on: choice)
                Button("Tick All") { choice.setShown(true) }.disabled(choice.shownOn == choice.rows.count)
                Button("Untick All") { choice.setShown(false) }.disabled(choice.shownOn == 0)
            }.padding(10)
            Table(choice.rows, sortOrder: $choice.order) {
                TableColumn("Add") { (t: ImportChoice.Row) in
                    Toggle("", isOn: Binding(get: { choice.on.contains(t.id) }, set: { choice.set(t.id, $0) })).labelsHidden()
                }.width(30)
                TableColumn("Issue type", value: \ImportChoice.Row.title) { (t: ImportChoice.Row) in
                    VStack(alignment: .leading, spacing: 1) { Text(t.title).lineLimit(1); Text(t.rule).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }.width(min: 200, ideal: 300)
                TableColumn("Severity", value: \ImportChoice.Row.severity) { (t: ImportChoice.Row) in Pill(text: t.severity.title, color: t.severity.color) }.width(74)
                TableColumn("Category", value: \ImportChoice.Row.category) { (t: ImportChoice.Row) in Text(t.category).lineLimit(1) }.width(min: 60, ideal: 80)
                TableColumn("Count", value: \ImportChoice.Row.count) { (t: ImportChoice.Row) in
                    Text(t.count == t.total ? "\(t.count)" : "\(t.count) of \(t.total)").monospacedDigit()
                }.width(min: 50, ideal: 80)
                TableColumn("Tool", value: \ImportChoice.Row.tool) { (t: ImportChoice.Row) in Text(t.tool).lineLimit(1) }.width(min: 60, ideal: 90)
                TableColumn("Matched check", value: \ImportChoice.Row.checkTitle) { (t: ImportChoice.Row) in Text(t.checkTitle).lineLimit(1).foregroundStyle(.secondary) }
            }
        }
    }
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if choice.unmatchedCount > 0 {
                HStack {
                    Text("\(choice.unmatchedCount) chosen types have no check yet. An AI model can look at them:").lineLimit(1)
                    ModelPicker(id: $driverID)
                    if driverID == Driver.claude.id { ClaudePicker(use: .sorting, label: "").labelsHidden().fixedSize() }
                    TextField("Notes", text: $notes, prompt: Text("Notes for it (optional)")).textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Text("\(choice.chosenCount) of \(report.findings.count) findings will be added").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add(); dismiss() }.disabled(choice.chosenCount == 0)
                Button("Add and Sort \(choice.unmatchedCount) Types") { addAndSort() }
                    .keyboardShortcut(.defaultAction).disabled(choice.unmatchedCount == 0 || driverID == nil)
            }
        }.padding(16)
    }
    private func addAndSort() {
        let types = choice.unmatched
        add()
        if let d = model.drivers.first(where: { $0.id == driverID }), let j = model.sort(types, with: d, notes: notes) { openWindow(id: "job", value: j.id) }
        dismiss()
    }
    private func add() { model.bench.add(report, choice.chosen); model.draft.kind = .validation }
}

@MainActor func readyDrivers(_ m: AppModel) -> [Driver] { m.drivers.filter { if case .ready = m.driverStates[$0.id] ?? .unknown { return true }; return false } }

struct ModelPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var id: UUID?
    var body: some View {
        Picker("Model", selection: $id) {
            Text("Choose").tag(UUID?.none)
            ForEach(readyDrivers(model)) { Text($0.name).tag(UUID?.some($0.id)) }
        }.labelsHidden().fixedSize()
    }
}

/// Which Claude model does a kind of work. Remembered for next time.
struct ClaudePicker: View {
    @Environment(AppModel.self) private var model
    let use: ModelUse
    var label = "Claude model"
    var body: some View {
        Picker(label, selection: Binding(get: { model.claudeModel(use) }, set: { model.claudeModels[use.rawValue] = $0 })) {
            if use == .summaries { Text(ClaudeModel.title(ClaudeModel.same)).tag(ClaudeModel.same) }
            ForEach(model.claudeChoices, id: \.self) { Text($0 == ClaudeModel.mythos ? "Mythos 5.2 (verified organizations)" : ClaudeModel.title($0)).tag($0) }
        }
    }
}
struct ClaudeNote: View {
    @Environment(AppModel.self) private var model
    let use: ModelUse
    var body: some View { if let n = ClaudeModel.note(model.claudeModel(use)) { Text(n).font(.callout).foregroundStyle(.secondary) } }
}

struct SortSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    let driver: Driver?
    @State private var driverID: UUID?
    @State private var notes = ""
    @State private var onlyShown = true
    @State private var types: [IssueType] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sort findings with AI").font(.title2).bold()
            Text("The model decides which of the lab's checks fits each issue type. One answer covers every finding of that type, and types that already have a check are skipped.").foregroundStyle(.secondary)
            Picker("Findings", selection: $onlyShown) {
                Text("Shown by the current filter (\(model.bench.shown.count))").tag(true)
                Text("All (\(model.bench.findings.count))").tag(false)
            }
            HStack { Text("Model"); ModelPicker(id: $driverID); if driverID == Driver.claude.id { ClaudePicker(use: .sorting, label: "").labelsHidden().fixedSize() } }
            if driverID == Driver.claude.id { ClaudeNote(use: .sorting) }
            TextField("Notes", text: $notes, prompt: Text("Notes for it, such as: only the login flow matters")).textFieldStyle(.roundedBorder)
            if readyDrivers(model).isEmpty { Problem("No model is ready. See AI models on the Status page.") }
            HStack {
                Text("\(types.count) issue types to sort").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sort") {
                    if let d = model.drivers.first(where: { $0.id == driverID }), let j = model.sort(types, with: d, notes: notes) { openWindow(id: "job", value: j.id) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(types.isEmpty || driverID == nil)
            }
        }
        .padding(22).frame(width: 520)
        .onAppear { driverID = driver?.id ?? readyDrivers(model).first?.id }
        .task(id: onlyShown) { types = await model.unsorted(onlyShown ? model.bench.shown : model.bench.findings) }
    }
}
