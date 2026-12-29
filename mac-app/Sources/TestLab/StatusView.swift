import SwiftUI
import LabKit

struct StatusView: View {
    @Environment(AppModel.self) private var model
    @State private var flow: SetupFlow?
    @State private var editing: Driver?
    @State private var boxCommand: BoxCommand?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch model.link {
                case .none, .unreachable: ConnectCard()
                case .connecting: Card { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Connecting to \(model.box?.host ?? "the box")…") } }
                case .needsInstall: InstallCard()
                case .connected:
                    HStack(alignment: .top, spacing: 18) { BoxCard(command: $boxCommand, flow: $flow); SetupCard(flow: $flow) }
                    PhonesSection(flow: $flow)
                }
                ModelsCard(editing: $editing)
            }.padding(22).frame(maxWidth: 1100, alignment: .leading)
        }
        .background(Color.page)
        .navigationTitle("Status")
        .toolbar {
            if model.link == .connected {
                Button { Task { await model.refresh(); await model.refreshDrivers(); await model.checkVersion() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            }
            if model.link != .none {
                Button("Disconnect") { Task { await model.disconnect() } }.disabled(model.active.contains { $0.phase != .done })
            }
        }
        .task(id: model.link) {
            while !Task.isCancelled, model.link == .connected {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { return }
                await model.refresh()
            }
        }
        .sheet(item: $flow) { SetupSheet(flow: $0) }
        .sheet(item: $editing) { DriverEditor(driver: $0) }
        .sheet(item: $boxCommand) { BoxCommandSheet(command: $0) }
    }
}

struct ConnectCard: View {
    @Environment(AppModel.self) private var model
    @State private var host = ""
    @State private var user = ""
    private var box: BoxConnection { BoxConnection(host: host, adminUser: user) }

    var body: some View {
        Card("Connect to a box", icon: "server.rack") {
            Text("Use a new box with only Ubuntu on it, or one that's partly or fully set up. The app works out what's left to do.").foregroundStyle(.secondary)
            TextField("Box address", text: $host, prompt: Text("IP address, Tailscale name, or SSH alias")).textFieldStyle(.roundedBorder)
            TextField("Your user name on the box", text: $user, prompt: Text("Your user name on the box")).textFieldStyle(.roundedBorder)
            if case .unreachable(let why) = model.link {
                Problem(why)
                if why.contains("Permission denied"), box.problem == nil {
                    HStack { Text("This Mac isn't allowed in yet. Set up its key, then connect again."); Button("Set Up Key in Terminal") { openTerminal(FirstSteps.sshKey(box)) } }
                }
            }
            HStack {
                Button("Connect") { Task { await model.connect(box) } }.buttonStyle(.borderedProminent).disabled(host.isEmpty || user.isEmpty)
                Button("Try a Simulated Box") { Task { await model.connectDemo() } }
            }
        }
        .onAppear { host = model.box?.host ?? ""; user = model.box?.adminUser ?? "" }
    }
}

struct InstallCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Card("Install the lab software", icon: "arrow.down.circle") {
            Text("The box answers, but it doesn't have the lab software yet. The installer asks which extras you want and for your password on the box. It takes about 10 minutes.")
            HStack {
                Button("Install in Terminal") { if let t = model.transport { openTerminal(t.terminalCommand(FirstSteps.install, as: .admin)) } }.buttonStyle(.borderedProminent)
                Button("Continue") { Task { await model.connect() } }
            }
            Text("When Terminal says it's finished, press Continue.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct BoxCard: View {
    @Environment(AppModel.self) private var model
    @Binding var command: BoxCommand?
    @Binding var flow: SetupFlow?
    private var testing: Bool { model.active.contains { $0.phase != .done } }
    var body: some View {
        Card(model.health.map { $0.host.isEmpty ? "Box" : $0.host } ?? "Box", icon: "server.rack") {
            if let h = model.health {
                Text("Up \(h.uptimeText)").foregroundStyle(.secondary)
                Meter(label: "Processor", value: h.load / Double(max(h.cores, 1)), text: String(format: "%.1f of %d", h.load, h.cores))
                Meter(label: "Memory", value: Double(h.memoryUsed) / 100, text: "\(h.memoryUsed)%")
                Meter(label: "Disk", value: Double(h.diskUsed) / 100, text: "\(h.diskUsed)%")
                ForEach(h.services.keys.sorted(), id: \.self) { k in
                    HStack { Text(BoxHealth.services[k] ?? k); Spacer(); Pill(text: h.services[k] == true ? "Running" : "Off", color: h.services[k] == true ? .green : .orange) }
                }
                if h.needsReboot { Label("Ubuntu wants a restart to finish an update.", systemImage: "arrow.triangle.2.circlepath") }
            }
            VersionRow(testing: testing, update: update)
            Menu("Box Actions") {
                Button("Check for Updates") { Task { await model.checkVersion() } }.disabled(model.checkingVersion)
                Button("Update Box…", action: update).disabled(testing)
                Divider()
                ForEach(BoxCommand.allCases) { c in Button(c.title + "…") { command = c } }
            }.fixedSize()
        }
    }
}

extension BoxCard {
    private func update() {
        if model.version?.state == .tooOld, let t = model.transport { openTerminal(t.terminalCommand(FirstSteps.update, as: .admin)) }
        else { flow = SetupFlow(model, .update) }
    }
}

/// Whether the box has what's on GitHub.
struct VersionRow: View {
    @Environment(AppModel.self) private var model
    let testing: Bool
    let update: () -> Void
    var body: some View {
        if let v = model.version {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Lab software")
                    Spacer()
                    if model.checkingVersion { ProgressView().controlSize(.small) }
                    Pill(text: v.title, color: v.canUpdate ? .orange : v.state == .unreachable ? .secondary : .green)
                }
                if !v.detail.isEmpty { Text(v.detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                if v.canUpdate {
                    if !v.changes.isEmpty {
                        DisclosureGroup("What's new") {
                            VStack(alignment: .leading, spacing: 3) { ForEach(Array(v.changes.enumerated()), id: \.offset) { Text("• " + $0.element) } }
                                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Button(v.state == .tooOld ? "Update in Terminal" : "Update…", action: update).disabled(testing)
                    if testing { Text("You can update once the test has finished.").font(.callout).foregroundStyle(.secondary) }
                }
            }
        } else if model.checkingVersion {
            HStack { Text("Lab software"); Spacer(); ProgressView().controlSize(.small) }
        }
    }
}

struct SetupCard: View {
    @Environment(AppModel.self) private var model
    @Binding var flow: SetupFlow?
    var body: some View {
        Card("Setup", icon: "checklist") {
            if let s = model.status {
                row("Claude signed in", s.claude_signed_in && s.remote_control, "Set Up", .claude)
                row(s.access_point.running ? "Lab Wi-Fi: \(s.access_point.ssid ?? "on")" : "Lab Wi-Fi", s.access_point.running, s.access_point.running ? "Show Code" : "Set Up", .accessPoint, always: true)
                row("At least one phone", !s.phones.isEmpty, "Add Android", .addAndroid)
                ForEach(s.phones.filter { $0.decryption_verified == nil }) { p in row("\(p.name): decryption proven", false, "Test", .test(p.name)) }
            } else {
                Text("See what's set up and what's left to do. Needs your password on the box.").foregroundStyle(.secondary)
                Button("Check Setup") { flow = SetupFlow(model, nil) }
            }
        }
    }
    private func row(_ title: String, _ done: Bool, _ button: String, _ action: SetupAction, always: Bool = false) -> some View {
        HStack {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Color.green : Color.secondary)
            Text(title)
            Spacer()
            if !done || always { Button(button) { flow = SetupFlow(model, action) }.controlSize(.small) }
        }
    }
}

struct PhonesSection: View {
    @Environment(AppModel.self) private var model
    @Binding var flow: SetupFlow?
    @State private var shown: Phone?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Phones").font(.title3).bold()
                Spacer()
                Menu("Add Phone") {
                    Button("Android…") { flow = SetupFlow(model, .addAndroid) }
                    Button("iPhone…") { flow = SetupFlow(model, .addIPhone) }
                }.fixedSize()
            }
            if model.phones.isEmpty { Text("No phones yet.").foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 18)], alignment: .leading, spacing: 18) {
                ForEach(model.phones) { p in PhoneCard(phone: p, flow: $flow) { shown = p } }
            }
        }
        .sheet(item: $shown) { p in
            VStack(spacing: 12) {
                PhoneScreen(phone: p)
                Button("Done") { shown = nil }.keyboardShortcut(.cancelAction)
            }.padding().frame(width: 420, height: 780)
        }
    }
}

struct PhoneCard: View {
    @Environment(AppModel.self) private var model
    let phone: Phone
    @Binding var flow: SetupFlow?
    let show: () -> Void
    @State private var pending: PhoneCommand?
    @State private var showSettings = false

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: phone.isAndroid ? "candybarphone" : "iphone").font(.title).foregroundStyle(phone.isConnected ? Color.lab : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(phone.name).font(.headline)
                    Text(phone.isAndroid ? "Android" : "iPhone").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Pill(text: state.0, color: state.1)
            }
            if let b = model.busy[phone.name] { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) } }
            else if let d = phone.decryption_verified { Text("Decryption proven \(String(d.prefix(10)))").font(.callout).foregroundStyle(.secondary) }
            if model.busy[phone.name] == nil, let s = model.settings[phone.name], !s.wrong.isEmpty {
                Button { showSettings = true } label: {
                    Label(s.wrong.count == 1 ? "1 setting needs attention" : "\(s.wrong.count) settings need attention", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                }.buttonStyle(.plain)
            }
            HStack {
                Button("Show Screen", action: show).disabled(!phone.isConnected)
                Menu("Actions") {
                    ForEach(PhoneCommand.allCases.filter { $0.applies(to: phone) }) { c in
                        Button(c.title(phone)) { if c.warning(phone) != nil { pending = c } else { Task { await model.run(c, on: phone) } } }
                    }
                    Divider()
                    if model.features.settings { Button("Phone Settings…") { showSettings = true }.disabled(!phone.isConnected) }
                    Button("Test HTTPS Decryption…") { flow = SetupFlow(model, .test(phone.name)) }
                    if !phone.switchable { Button("Set Up Power Control…") { flow = SetupFlow(model, .power(phone.name)) }.disabled(!phone.isConnected) }
                    Button("Install Certificate…") { flow = SetupFlow(model, .certificate(phone.name)) }
                    Button("Remove from Lab…") { flow = SetupFlow(model, .remove(phone.name)) }
                }.fixedSize().disabled(model.busy[phone.name] != nil || model.isTesting(phone.name))
            }
        }
        .sheet(isPresented: $showSettings) { PhoneSettingsSheet(phone: phone) }
        .confirmationDialog(pending?.title(phone) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { c in
            Button(c.title(phone)) { Task { await model.run(c, on: phone) } }
        } message: { c in Text(c.warning(phone) ?? "") }
    }
    private var state: (String, Color) {
        if model.isTesting(phone.name) || phone.capturing != nil { return ("Testing", .lab) }
        if phone.isConnected { return ("Connected", .green) }
        return phone.switchable ? ("Off", .secondary) : (phone.state.capitalized, .orange)
    }
}

struct PhoneSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let phone: Phone
    private var busy: Bool { model.busy[phone.name] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings on \(phone.name)").font(.title2).bold()
                Text("What this phone needs so tests aren't interrupted. The ones the box can change are also fixed at the start of every test.").foregroundStyle(.secondary)
            }
            if let s = model.settings[phone.name] {
                if s.parked { Text("The phone is parked, so it's in airplane mode with its screen off. That changes when a test starts.").font(.callout).foregroundStyle(.secondary) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { ForEach(s.checks) { c in row(c, parked: s.parked) } }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if !busy { Text("Not checked yet.").foregroundStyle(.secondary) }
            Spacer()
            HStack {
                if let b = model.busy[phone.name] { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) }
                Spacer()
                Button("Check Again") { Task { await model.checkSettings(phone) } }.disabled(busy)
                if model.settings[phone.name]?.checks.contains(where: \.fixable) == true {
                    Button("Fix All") { Task { await model.checkSettings(phone, fix: true) } }.disabled(busy)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 540, height: 500)
        .task { if model.settings[phone.name] == nil { await model.checkSettings(phone) } }
    }
    private func row(_ c: PhoneSettings.Check, parked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: c.ok == true ? "checkmark.circle.fill" : c.ok == false && !parked ? "exclamationmark.triangle.fill" : "questionmark.circle")
                .foregroundStyle(c.ok == true ? Color.green : c.ok == false && !parked ? Color.orange : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title)
                Text("Now: \(c.value)").font(.callout).foregroundStyle(.secondary)
                if c.ok != true, !c.how.isEmpty { Text(c.how).font(.callout).textSelection(.enabled) }
            }
            Spacer()
            if c.fixable { Button("Fix") { Task { await model.checkSettings(phone, fix: true, only: c.id) } }.controlSize(.small).disabled(busy) }
        }
    }
}

struct ModelsCard: View {
    @Environment(AppModel.self) private var model
    @Binding var editing: Driver?
    @State private var checking = false
    @State private var choosing = false
    var body: some View {
        Card("AI models", icon: "sparkles") {
            ForEach(model.drivers) { d in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) { Text(d.name).bold(); Text(state(d).0).font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Pill(text: state(d).1, color: state(d).2)
                    if d.kind == .openAICompatible { Button("Edit…") { editing = d }.controlSize(.small) }
                    else { Button("Models…") { choosing = true }.controlSize(.small).help("Which Claude model does what") }
                }
                if d.isBotdev, !model.isDemo { LocalModelControls() }
            }
            HStack {
                Button("Add a Model Server…") { editing = Driver(name: "", kind: .openAICompatible, baseURL: "http://localhost:1234/v1") }
                if !model.drivers.contains(where: \.isBotdev) { Button("Add bot.dev") { model.save(.botdev, apiKey: nil); Task { await model.refreshDrivers() } } }
                Button("Check Again") { Task { checking = true; await model.refreshDrivers(); checking = false } }.disabled(checking)
                if checking { ProgressView().controlSize(.small) }
            }
            Text("Claude runs on the box. Other models run wherever their server is, and this app passes their tool calls to the box.").font(.callout).foregroundStyle(.secondary)
        }.sheet(isPresented: $choosing) { ClaudeSheet() }
    }
    private func state(_ d: Driver) -> (String, String, Color) {
        switch model.driverStates[d.id] ?? .unknown {
        case .unknown: return ("Not checked yet", "Unknown", .secondary)
        case .ready(let s): return (s, "Ready", .green)
        case .unavailable(let s): return (s, "Not available", .orange)
        }
    }
}

/// Which Claude model does what, in one place. The same choices are where the work is started.
struct ClaudeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var said: [String: String] = [:]
    @State private var asking: String?
    private var used: [String] { var s: [String] = []; for u in ModelUse.allCases { let m = model.claudeModel(u); if m != ClaudeModel.same, !s.contains(m) { s.append(m) } }; return s }

    var body: some View {
        Form {
            Section("Which Claude model does what") { ForEach(ModelUse.allCases) { ClaudePicker(use: $0, label: $0.title) } }
            Section("Can this account use them?") {
                ForEach(used, id: \.self) { m in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(ClaudeModel.title(m)); Spacer()
                            if asking == m { ProgressView().controlSize(.small) } else { Text(said[m] ?? "Not tried").foregroundStyle(.secondary).lineLimit(3) }
                        }
                        if let n = ClaudeModel.note(m) { Text(n).font(.callout).foregroundStyle(.secondary) }
                    }
                }
                Button("Try Them") { Task { for m in used { asking = m; said[m] = await model.tryClaude(m) }; asking = nil } }.disabled(asking != nil || model.link != .connected)
                Text("Asks each one a short question, which counts toward your usage.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Other models") {
                ForEach(model.otherClaude, id: \.self) { n in HStack { Text(n); Spacer(); Button("Remove") { model.removeClaude(n) }.controlSize(.small) } }
                HStack { TextField("Name", text: $name, prompt: Text("claude-opus-5-5")); Button("Add") { model.addClaude(name); name = "" }.disabled(name.isEmpty) }
                Text("Add a full name to stay on one version. Opus, Sonnet, Haiku and Fable always mean the newest one the box's Claude Code knows.").font(.callout).foregroundStyle(.secondary)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.formStyle(.grouped).frame(width: 540, height: 620)
    }
}

struct DriverEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var driver: Driver
    @State private var key = ""
    @State private var models: [String] = []
    @State private var note = ""

    var body: some View {
        Form {
            TextField("Name", text: $driver.name, prompt: Text("LM Studio"))
            TextField("Address", text: $driver.baseURL, prompt: Text("http://localhost:1234/v1"))
            SecureField("API key (if it needs one)", text: $key)
            HStack {
                if driver.isBotdev { Text("Uses whichever model is loaded.").foregroundStyle(.secondary) }
                else if models.isEmpty { TextField("Model", text: $driver.model) }
                else { Picker("Model", selection: $driver.model) { ForEach(models, id: \.self) { Text($0).tag($0) } } }
                if !driver.isBotdev { Button("Find Models") { Task { await find() } } }
            }
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
            Text("Works with LM Studio, Ollama and other servers that speak the OpenAI chat format. Pick a model that supports tool use. What's on the phone's screen is sent to this server.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                if model.drivers.contains(where: { $0.id == driver.id }) {
                    Button("Remove", role: .destructive) { model.remove(driver); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.save(driver, apiKey: key)
                    Task { await model.refreshDrivers() }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(driver.name.isEmpty || driver.baseURL.isEmpty)
            }
        }
        .formStyle(.grouped).frame(width: 520)
        .task { key = await model.apiKey(driver) ?? "" }
    }
    private func find() async {
        switch await AgentRunner.models(driver, apiKey: key.isEmpty ? nil : key) {
        case .success(let m):
            models = m; note = m.isEmpty ? "The server has no models loaded." : ""
            if !m.contains(driver.model) { driver.model = m.first ?? "" }
        case .failure(let e): models = []; note = e.message
        }
    }
}

struct BoxCommandSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let command: BoxCommand
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(command.title).font(.title2).bold()
            if let w = command.warning { Text(w) }
            if model.adminPassword == nil { SecureField("Your password on the box", text: $password) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(command.title) {
                    let p = model.adminPassword ?? password
                    Task { await model.run(command, password: p) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(model.adminPassword == nil && password.isEmpty)
            }
        }.padding(20).frame(width: 420)
    }
}
