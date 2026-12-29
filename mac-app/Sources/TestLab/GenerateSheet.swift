import SwiftUI
import UniformTypeIdentifiers
import LabKit

/// Has a model write attack paths from scan files, an app file, or both.
struct GenerateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    let done: @MainActor (String) -> Void
    @State private var request = PathRequest()
    @State private var driverID: UUID?
    @State private var choosing = false
    @State private var kinds: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Generate attack paths").font(.title2).bold()
            Text("A model looks for ways through the app from what you give it. The paths are ideas until you test them.").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Add Files…") { choosing = true }
                    Text("Any number of scan files about one app, and the app itself (.apk or .ipa). Either is enough. SARIF, MobSF, HAR, PCAP, CycloneDX, JSON and CSV are recognized by what's in them.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(request.scans.map(\.name), id: \.self) { n in row(n, "doc.text.magnifyingglass", kinds[n] ?? "Reading…") { request.scans.removeAll { $0.name == n } } }
                if let a = request.app { row(a.lastPathComponent, "app.dashed", "the app") { request.app = nil } }
                if request.app?.pathExtension.lowercased() == "ipa", request.scans.isEmpty {
                    Problem("For an iPhone app the model sees settings, names and text, not the code. Adding a scan file gives better paths.")
                }
                if request.app != nil, !model.features.appFiles { Problem("Reading an app file needs newer lab software on the box. Update it on the Status page.") }
            }
            Divider()
            HStack { SkillPicker(skill: $request.skill, forPaths: true).fixedSize(); if model.skills.filter(\.forPaths).isEmpty { Text("Add skills on the Skills page.").font(.callout).foregroundStyle(.secondary) } }
            TextEditor(text: $request.prompt).font(.body).padding(6).frame(height: 90)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            Text(request.skill == nil ? "Say what to look for, or leave this empty to look for anything." : "Anything to add to the skill (optional).").font(.callout).foregroundStyle(.secondary)
            HStack { Text("Model"); ModelPicker(id: $driverID); if driver?.kind == .claude { ClaudePicker(use: .paths, label: "").labelsHidden().fixedSize() }; Spacer(); TextField("App ID", text: $request.appID, prompt: Text("App ID, if the files don't say")).textFieldStyle(.roundedBorder).frame(width: 240) }
            if driver?.kind == .claude { ClaudeNote(use: .paths) }
            Text(note).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Generate") {
                    if let d = driver, let j = model.generate(request, with: d, done: done) { openWindow(id: "job", value: j.id); dismiss() }
                }.keyboardShortcut(.defaultAction).disabled(request.isEmpty || driver == nil || (request.app != nil && !model.features.appFiles))
            }
        }
        .padding(22).frame(width: 660)
        .onAppear { driverID = readyDrivers(model).first?.id }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data], allowsMultipleSelection: true) { r in if case .success(let u) = r { add(u) } }
        .dropDestination(for: URL.self) { urls, _ in add(urls); return !urls.isEmpty }
    }
    private var driver: Driver? { model.drivers.first { $0.id == driverID } }
    private var note: String {
        let app = request.app == nil ? "" : "The app file goes to your box only, and isn't installed or run. "
        guard let d = driver else { return app + "No model is chosen. See AI models on the Status page." }
        return app + (d.kind == .claude ? "Claude gets the scan's findings and the parts of the app it looks at. Use a local model to keep those on your own machines." : "The findings, and the parts of the app it looks at, go to \(d.name) at \(d.baseURL).")
    }
    private func row(_ name: String, _ icon: String, _ kind: String, _ remove: @escaping () -> Void) -> some View {
        HStack { Image(systemName: icon).foregroundStyle(Color.lab); Text(name).lineLimit(1); Text(kind).font(.callout).foregroundStyle(.secondary).lineLimit(1); Spacer(); Button("Remove", action: remove).controlSize(.small) }
    }
    private func add(_ urls: [URL]) {
        for u in urls {
            if PathRequest.isApp(u) { request.app = u; continue }
            let access = u.startAccessingSecurityScopedResource(); defer { if access { u.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: u) else { model.message = "\(u.lastPathComponent) couldn't be read."; continue }
            request.scans.removeAll { $0.name == u.lastPathComponent }; request.scans.append((u.lastPathComponent, d))
            let n = u.lastPathComponent; kinds[n] = nil
            Task { let k = await Task.detached { ScanDigest.read(d, name: n, limit: 20_000).kind }.value; kinds[n] = k }
        }
    }
}
