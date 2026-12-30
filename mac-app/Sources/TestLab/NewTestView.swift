import SwiftUI
import UniformTypeIdentifiers
import LabKit

/// Settings on the left, what to do on the right. Neither side grows with the number of findings.
struct NewTestView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav

    private var phone: Phone? { model.phones.first { $0.name == model.draft.phone } }
    private var driver: Driver? { model.drivers.first { $0.id == model.draftDriver } }

    var body: some View {
        if model.link != .connected {
            ContentUnavailableView("Not connected", systemImage: "server.rack", description: Text("Connect to a box on the Status page first."))
        } else {
            VStack(spacing: 0) {
                HSplitView {
                    TestSettings(phone: phone, driver: driver).frame(minWidth: 320, idealWidth: 360, maxWidth: 440, maxHeight: .infinity)
                    Group {
                        if model.draft.kind == .validation { FindingsPanel(driver: driver) } else { CapturePanel(driver: driver) }
                    }.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                HStack(spacing: 12) {
                    if let w = whyNot { Image(systemName: "info.circle").foregroundStyle(.secondary); Text(w).foregroundStyle(.secondary) }
                    else if model.draft.kind == .validation { Text("\(model.bench.on.count) finding\(model.bench.on.count == 1 ? "" : "s") will be tested on \(model.draft.phone).") }
                    Spacer()
                    Button("Start Test") { start() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(whyNot != nil)
                }.padding(14).background(Color.card)
            }.navigationTitle("New Test")
        }
    }

    private var whyNot: String? {
        let d = model.draft
        guard let p = phone else { return "Choose a phone." }
        if model.isTesting(p.name) { return "\(p.name) is being used for a test. Choose another phone, or wait." }
        if !p.isAndroid, !p.isConnected, !p.switchable { return "Connect and unlock \(p.name) first." }
        if !d.app.isEmpty, !AppSource.isAppID(d.app) { return "That doesn't look like an app ID." }
        if d.kind == .validation, d.app.isEmpty { return "Choose the app the findings are about." }
        if d.kind == .validation, model.bench.on.isEmpty { return "Import a report and turn on the findings to test." }
        if let r = driver {
            if case .unavailable(let s) = model.driverStates[r.id] ?? .unknown { return "\(r.name): \(s)" }
            if d.kind == .capture, d.skill == nil, d.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Say what \(r.name) should do, or choose a skill." }
        }
        return nil
    }
    private func start() {
        var s = model.draft
        s.driver = driver
        s.skill = driver == nil ? nil : model.skill(s.skill?.id)   // as it is now, not as it was when chosen
        if s.kind == .validation { s.findings = model.bench.chosen; s.reports = model.bench.reports; s.before = model.bench.log }
        if s.app.isEmpty { s.resetApp = false; s.uninstallAfter = false; s.alter = false }
        if let r = model.launch(s) { nav.run = r.id; nav.page = .running }
    }
}

struct TestSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    let phone: Phone?
    let driver: Driver?
    @State private var apps: [String] = []
    @State private var loading = false
    @State private var storeLink = ""
    @State private var installing = false
    private var busy: Bool { loading || model.busy[model.draft.phone] != nil }

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Test") {
                Picker("Type", selection: $model.draft.kind) { ForEach(RunRecord.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Phone", selection: $model.draft.phone) {
                    Text("Choose").tag("")
                    ForEach(model.phones) { p in Text(model.isTesting(p.name) ? "\(p.name) (testing)" : p.isConnected ? p.name : "\(p.name) (\(p.state))").tag(p.name) }
                }
                Picker("Who uses the phone", selection: $model.draftDriver) {
                    Text("Me").tag(UUID?.none)
                    ForEach(model.drivers) { d in Text(name(d)).tag(UUID?.some(d.id)) }
                }
                if driver?.kind == .claude { ClaudePicker(use: model.draft.kind == .capture ? .capture : .validation); ClaudeNote(use: model.draft.kind == .capture ? .capture : .validation) }
                // Always there, and says what's missing when it can't be used
                SkillPicker(skill: $model.draft.skill, forPaths: false).disabled(driver == nil || model.skills.isEmpty)
                if model.skills.isEmpty { HStack { Text("No skills yet.").font(.callout).foregroundStyle(.secondary); Button("Add on the Skills Page") { nav.page = .skills }.buttonStyle(.link).font(.callout) } }
                else if driver == nil { Text("A skill guides a model. To use one, choose a model under \"Who uses the phone\".").font(.callout).foregroundStyle(.secondary) }
            }
            if model.draft.kind == .validation, let d = driver {
                Section("Extra instructions") {
                    TextField("Instructions", text: $model.draft.prompt, prompt: Text("Optional"), axis: .vertical).labelsHidden().lineLimit(3...12)
                    Text("Added to what \(d.name) is told about the findings. It won't sign in, buy or send anything unless you give that exact step.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("App") {
                TextField("App ID", text: $model.draft.app, prompt: Text("com.example.app"))
                if !apps.isEmpty {
                    Picker("Installed", selection: $model.draft.app) {
                        Text("Choose").tag("")
                        if !model.draft.app.isEmpty, !apps.contains(model.draft.app) { Text(model.draft.app).tag(model.draft.app) }
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }
                }
                HStack {
                    Button("List Installed") { if let p = phone { Task { loading = true; apps = await model.apps(on: p); loading = false } } }
                    Button("Install File…") { installing = true }
                    if busy { ProgressView().controlSize(.small) }
                }.disabled(phone == nil || busy)
                if phone?.isAndroid == true {
                    Text("For a split app, choose its .xapk, .apks or .apkm file, or all its .apk files together.").font(.callout).foregroundStyle(.secondary)
                }
                if let b = model.busy[model.draft.phone] { Text(b).font(.callout).foregroundStyle(.secondary) }
                TextField("Store link", text: $storeLink, prompt: Text("Google Play or App Store"))
                Button("Open Store on Phone") {
                    guard let p = phone else { return }
                    if let id = AppSource.store(storeLink)?.appID { model.draft.app = id }
                    Task { await model.openStore(storeLink, on: p) }
                }.disabled(phone == nil || storeLink.isEmpty || busy)
                Text("Then tap Install on the phone, or through Show Screen on the Status page.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Options") {
                TextField("Name", text: $model.draft.label, prompt: Text(model.draft.app.isEmpty ? "optional" : model.draft.app))
                Toggle("Record the screen", isOn: $model.draft.recordScreen).disabled(!model.features.recording)
                if !model.features.recording { Text("Needs the newer lab software: run bootstrap.sh on the box again.").font(.callout).foregroundStyle(.secondary) }
                if phone?.isAndroid == true {
                    Toggle("Clear the app's data first", isOn: $model.draft.resetApp).disabled(model.draft.app.isEmpty)
                }
                Toggle("Change replies and craft input", isOn: $model.draft.alter).disabled(model.draft.app.isEmpty || !model.features.alter)
                if model.draft.alter {
                    Text("Replies to this phone can be changed, and the app can be handed crafted links and files. Only harmless markers are used, and requests to servers aren't changed. For apps you're allowed to test.").font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Stop changes on servers", isOn: $model.draft.protect).disabled(!model.features.shield)
                Text(!model.features.shield ? "Needs the newer lab software: update the box on the Status page." : model.draft.protect
                     ? "Requests that would delete, buy, pay, sign up or change something never leave the box. The app sees an error instead."
                     : "Whatever is pressed in the app really happens on its servers.").font(.callout).foregroundStyle(.secondary)
                Toggle("Uninstall the app afterwards", isOn: $model.draft.uninstallAfter).disabled(model.draft.app.isEmpty || !model.features.uninstall)
                if model.draft.uninstallAfter {
                    Text(phone?.isAndroid == false ? "Removes the app and its data. To run the test again, install the app again first."
                         : "Removes the app and its data. The box keeps a copy of the app, and puts it back if you run the test again.").font(.callout).foregroundStyle(.secondary)
                }
                if let p = phone, p.isAndroid || p.switchable { Toggle(p.switchable ? "Turn the phone off afterwards" : "Park the phone afterwards", isOn: $model.draft.turnOffAfter) }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.draft.phone) { apps = [] }
        .fileImporter(isPresented: $installing, allowedContentTypes: [.data], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r, let p = phone else { return }
            Task {
                let open = urls.filter { $0.startAccessingSecurityScopedResource() }; defer { open.forEach { $0.stopAccessingSecurityScopedResource() } }
                let new = await model.install(urls, on: p)
                if let id = new.first { model.draft.app = id }
                apps = await model.apps(on: p)
            }
        }
    }
    private func name(_ d: Driver) -> String {
        if case .unavailable = model.driverStates[d.id] ?? .unknown { return "\(d.name) (not available)" }
        return d.name
    }
}

struct CapturePanel: View {
    @Environment(AppModel.self) private var model
    let driver: Driver?
    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            if let d = driver {
                Text(model.draft.skill.map { "Anything to add to \"\($0.name)\"?" } ?? "What should \(d.name) do?").font(.title3).bold()
                TextEditor(text: $model.draft.prompt).font(.body).padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
                Text("Say which screens to visit and what to look out for. It won't sign in, buy or send anything unless you give that exact step.").font(.callout).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("You'll use the phone", systemImage: "hand.tap", description: Text("The capture starts when you press Start Test. Use the phone in your hand or on the Running Tests page, then press Stop."))
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.page)
    }
}

struct TranscriptRow: View {
    let item: TranscriptItem
    @State private var open = false
    var body: some View {
        switch item.kind {
        case .model: MarkdownView(item.text)
        case .note: Text(item.text).foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
        case .error: Label(item.title.isEmpty ? item.text : "\(item.title): \(item.text)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).textSelection(.enabled)
        default:
            DisclosureGroup(isExpanded: $open) {
                Text(item.text).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack {
                    Text(item.kind == .toolCall ? "→ \(item.title)" : item.kind == .toolResult ? "← \(item.title)" : item.title).font(.callout.weight(.medium))
                    if !open { Text(item.text.prefix(120).replacingOccurrences(of: "\n", with: " ")).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
        }
    }
}
