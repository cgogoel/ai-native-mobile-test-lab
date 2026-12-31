import SwiftUI
import Security
import LabKit

@main struct TestLabApp: App {
    @State private var model: AppModel
    @State private var nav = Navigation()
    @State private var update: AppUpdate
    init() {
        let info = Bundle.main.infoDictionary ?? [:]
        _update = State(initialValue: AppUpdate(updater: Updater(app: Bundle.main.bundleURL, info: info), current: info["CFBundleShortVersionString"] as? String ?? "?", quit: leave))
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        _model = State(initialValue: AppModel(base: support.appendingPathComponent("TestLab"), secrets: Keychain()))
    }
    var body: some Scene {
        WindowGroup("Test Lab") {
            MainView().environment(model).environment(nav).environment(update).tint(Color.lab).frame(minWidth: 1080, minHeight: 680)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.localServer.quit() }
        }
        .commands {
            CommandGroup(after: .appInfo) { Button("Check for Updates…") { Task { await update.check(asked: true) } } }
        }
        // Output of background work, in a window of its own so the main one stays usable
        WindowGroup("Activity", id: "job", for: UUID.self) { id in
            JobWindow(id: id.wrappedValue).environment(model).tint(Color.lab).frame(minWidth: 520, minHeight: 420)
        }
    }
}

/// Quits, whatever is open. An update is waiting for this process to end, so it can't be left hanging.
@MainActor func leave() {
    let app = NSApplication.shared
    for w in app.windows { w.preventsApplicationTerminationWhenModal = false }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {   // only gets here if macOS still refused
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: app)
        exit(0)
    }
    app.terminate(nil)
}

@MainActor @Observable final class Navigation {
    var page: Page? = .status
    var run: UUID?
}

final class Keychain: SecretStore {
    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "TestLab", kSecAttrAccount as String: key]
    }
    func get(_ key: String) -> String? {
        var q = query(key); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    func set(_ key: String, _ value: String?) {
        SecItemDelete(query(key) as CFDictionary)
        guard let value else { return }
        var q = query(key); q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

/// Runs one command in a new Terminal window.
@MainActor func openTerminal(_ command: String) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("testlab-\(UUID().uuidString.prefix(8)).command")
    do {
        try "#!/bin/bash\nclear\n\(command)\necho\necho 'Finished. You can close this window.'\nrm -f \"$0\"\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    } catch { NSSound.beep() }
}

enum Page: String, CaseIterable, Identifiable {
    case status = "Status", test = "New Test", paths = "Attack Paths", skills = "Skills", studies = "Studies", running = "Running Tests", results = "Results"
    var id: String { rawValue }
    var icon: String { switch self { case .status: return "server.rack"; case .test: return "plus.circle"; case .paths: return "point.topleft.down.to.point.bottomright.curvepath"; case .skills: return "book.closed"; case .studies: return "chart.bar.xaxis"; case .running: return "waveform.path.ecg"; case .results: return "folder" } }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav

    @Environment(AppUpdate.self) private var update

    var body: some View {
        @Bindable var nav = nav
        @Bindable var model = model
        @Bindable var update = update
        NavigationSplitView {
            List(Page.allCases, selection: $nav.page) { p in
                Label(p.rawValue, systemImage: p.icon).badge(p == .running ? going : 0).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { VStack(spacing: 10) { UpdateNotice(); JobList(); LinkBadge() }.padding(12) }
        } detail: {
            switch nav.page ?? .status {
            case .status: StatusView()
            case .test: NewTestView()
            case .paths: AttackPathsView()
            case .skills: SkillsView()
            case .studies: StudiesView()
            case .running: RunningView()
            case .results: ResultsView()
            }
        }
        .task {
            await model.load()
            if model.link == .none, model.box != nil { await model.connect() }
        }
        .task { while !Task.isCancelled { await update.check(asked: false); try? await Task.sleep(nanoseconds: 3_600_000_000_000) } }
        .sheet(item: $model.importing) { ImportSheet(choice: $0) }
        .sheet(isPresented: $update.showing) { UpdateSheet(testing: going > 0) }
        .alert("Test Lab", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
    private var going: Int { model.active.filter { $0.phase != .done }.count }
}

/// Background work, always in view at the bottom of the sidebar.
struct JobList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(model.jobs.filter { $0.state == .running || $0.hasWindow }.prefix(3))) { j in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if j.state == .running { ProgressView().controlSize(.small) } else { Circle().fill(j.state.color).frame(width: 8, height: 8) }
                        Text(j.title).font(.callout).lineLimit(2)
                    }
                    if j.state == .running, let p = j.progress { ProgressView(value: p) }
                    HStack {
                        if j.hasWindow { Button("Output") { openWindow(id: "job", value: j.id) } }
                        if j.state == .running { Button("Stop") { j.stop() } } else { Button("Dismiss") { model.dismiss(j) } }
                    }.controlSize(.small)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.card))
            }
        }
    }
}

struct JobWindow: View {
    @Environment(AppModel.self) private var model
    let id: UUID?
    var body: some View {
        if let j = model.job(id) {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(j.title).font(.title3).bold()
                        Spacer()
                        Pill(text: j.state.title, color: j.state.color)
                        Elapsed(from: j.started, to: j.ended)
                        if j.state == .running { Button("Stop", role: .destructive) { j.stop() } }
                    }
                    if let p = j.progress { ProgressView(value: p) }
                    if !j.detail.isEmpty { Text(j.detail).font(.callout).foregroundStyle(.secondary) }
                }.padding(16)
                Divider()
                TranscriptView(items: j.log, writing: j.writing, working: j.state == .running, follow: true)
                if j.state != .running, j.title.hasPrefix("Sorting") {
                    Divider()
                    Text(j.state == .stopped ? "Everything sorted before you stopped is kept." : "The findings table is up to date.").font(.callout).foregroundStyle(.secondary).padding(10)
                }
            }.navigationTitle(j.title)
        } else { ContentUnavailableView("This work has finished", systemImage: "checkmark.circle") }
    }
}

struct LinkBadge: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
    }
    private var color: Color {
        switch model.link { case .connected: return .green; case .connecting: return .yellow; case .none: return .gray; default: return .red }
    }
    private var text: String {
        switch model.link {
        case .connected: return model.isDemo ? "Simulated box" : (model.box?.host ?? "Connected")
        case .connecting: return "Connecting…"
        case .none: return "Not connected"
        case .needsInstall: return "Needs software"
        case .unreachable: return "Can't reach box"
        }
    }
}
