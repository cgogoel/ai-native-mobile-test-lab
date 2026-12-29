import SwiftUI
import LabKit

/// Loads and unloads bot.dev's model on this Mac.
struct LocalModelControls: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    private var server: LocalServer { model.localServer }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                switch server.state {
                case .notInstalled:
                    Text("Install it from bot.dev/local, then press Check Again.").font(.callout).foregroundStyle(.secondary)
                case .off, .failed: Button("Load Model…") { choosing = true }
                case .loading:
                    ProgressView().controlSize(.small)
                    if let s = server.started { Elapsed(from: s, to: nil) }
                    Button("Cancel") { Task { await model.unloadLocal() } }
                case .on: Button("Unload") { Task { await model.unloadLocal() } }
                case .unloading: ProgressView().controlSize(.small); Text("Unloading…").foregroundStyle(.secondary)
                }
            }.controlSize(.small)
            if case .failed(let s) = server.state { Problem(s) }
            if case .on = server.state, server.callsTools == false { Problem("This model didn't use a tool when asked, so it may not be able to use a phone. It can still sort findings and write summaries.") }
            if server.state == .loading || isFailed, !server.output.isEmpty {
                Text(server.output).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(14)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.page))
            }
        }.sheet(isPresented: $choosing) { LoadModelSheet() }
    }
    private var isFailed: Bool { if case .failed = server.state { return true }; return false }
}

struct LoadModelSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var size: Int?
    @State private var plan = ""
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Load a bot.dev model").font(.title2).bold()
            Picker("Size", selection: $size) {
                Text("Best for this Mac").tag(Int?.none)
                ForEach(LocalServer.sizes().reversed(), id: \.self) { n in Text("The \(n) GB one").tag(Int?.some(n)) }
            }.fixedSize()
            Text("The sizes are the Macs each model is made for. A smaller one leaves more memory for other apps.").font(.callout).foregroundStyle(.secondary)
            ScrollView {
                Group { if asking { ProgressView().controlSize(.small) } else { Text(plan).font(.system(.caption, design: .monospaced)).textSelection(.enabled) } }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.frame(height: 170).background(RoundedRectangle(cornerRadius: 8).fill(Color.card))
            Text("If the plan lists a download, that starts when you press Load, and can be tens of gigabytes. Unload models in LM Studio first: two at once may not fit. The model is unloaded when this app quits.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Load") { model.loadLocal(size: size); dismiss() }.keyboardShortcut(.defaultAction).disabled(asking)
            }
        }
        .padding(22).frame(width: 560)
        .task(id: size) {
            asking = true
            let p = await model.localServer.preview(size: size, model.drivers.first(where: \.isBotdev) ?? .botdev)
            if !Task.isCancelled { plan = p; asking = false }
        }
    }
}
