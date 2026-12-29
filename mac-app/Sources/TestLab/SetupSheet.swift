import SwiftUI
import CoreImage.CIFilterBuiltins
import LabKit

struct SetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let flow: SetupFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(flow.action?.title ?? "Check setup").font(.title2).bold().padding(20)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(flow.entries) { EntryView(entry: $0).id($0.id) }
                        if let w = flow.waiting {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Waiting for \(w.text)") }
                        } else if flow.question == nil, flow.result == nil { ProgressView().controlSize(.small) }
                        if let r = flow.result, !r.ok {
                            Label(r.message ?? (r.reason == "cancelled" ? "Cancelled." : r.reason == "not_authorized" ? "The box didn't accept that password." : "This step didn't finish."),
                                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        Color.clear.frame(height: 1).id(-1)
                    }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: flow.entries.count) { withAnimation { scroll.scrollTo(-1, anchor: .bottom) } }
            }
            Divider()
            HStack {
                if let q = flow.question { QuestionView(flow: flow, question: q).id(q.id) }
                else {
                    Spacer()
                    if flow.installing { Text("Installing. This can't be stopped partway.").foregroundStyle(.secondary) }
                    else if flow.result != nil { Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
                    else { Button(flow.waiting?.skippable == true ? "Skip" : "Cancel") { flow.cancel() } }
                }
            }.padding(20)
        }
        .frame(width: 600, height: 620)
        .interactiveDismissDisabled(flow.result == nil || flow.installing)
        .task {
            await flow.run()
            if flow.action == nil, flow.result?.ok == true { dismiss() }
        }
        .onDisappear { flow.close() }
    }
}

struct EntryView: View {
    let entry: SetupFlow.Entry
    var body: some View {
        switch entry.kind {
        case .heading: Text(entry.text).font(.headline)
        case .text: Text(entry.text).textSelection(.enabled)
        case .hint: Text(entry.text).foregroundStyle(.secondary)
        case .notice: Label(entry.text, systemImage: "info.circle").textSelection(.enabled)
        case .log:
            DisclosureGroup("Installer output") {
                Text(entry.text).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .steps(let list):
            VStack(alignment: .leading, spacing: 6) {
                if !entry.text.isEmpty { Text(entry.text).bold() }
                ForEach(Array(list.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline) { Text("\(i + 1).").monospacedDigit(); Text(s).textSelection(.enabled) }
                }
            }
        case .qr(let data, let fallback):
            HStack(alignment: .top, spacing: 16) {
                if let i = qrImage(data) { Image(nsImage: i).interpolation(.none).resizable().frame(width: 190, height: 190) }
                if !fallback.isEmpty { Text(fallback).textSelection(.enabled) }
            }
        }
    }
}

func qrImage(_ s: String) -> NSImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(s.utf8); f.correctionLevel = "M"
    // The white border matters: phones won't read a code that runs into a dark window
    guard let code = f.outputImage else { return nil }
    let page = CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -3, dy: -3))
    guard let cg = CIContext().createCGImage(code.composited(over: page), from: page.extent) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

struct QuestionView: View {
    let flow: SetupFlow
    let question: SetupQuestion
    @State private var text = ""
    @State private var save = false
    @State private var opened = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if question.retry { Text("That password wasn't right. Try again.").foregroundStyle(.orange) }
            Text(question.text)
            switch question.kind {
            case .text: TextField("", text: $text).onSubmit(submit)
            case .password:
                SecureField("Password on the box", text: $text).onSubmit(submit)
                Toggle("Save in this Mac's keychain", isOn: $save)
            case .choice:
                ForEach(question.options) { o in
                    Button { flow.answer(.string(o.id)) } label: { Text(o.label).frame(maxWidth: .infinity, alignment: .leading) }
                }
            default: EmptyView()
            }
            HStack {
                Button("Cancel") { flow.cancel() }.keyboardShortcut(.cancelAction)
                Spacer()
                switch question.kind {
                case .continue: Button("Continue") { flow.answer(.bool(true)) }.keyboardShortcut(.defaultAction)
                case .confirm:
                    Button(question.no) { flow.answer(.bool(false)) }
                    Button(question.yes) { flow.answer(.bool(true)) }.keyboardShortcut(.defaultAction)
                case .text, .password: Button("Continue", action: submit).keyboardShortcut(.defaultAction).disabled(text.isEmpty)
                case .terminal:
                    Button("Open Terminal") { openTerminal(flow.terminalCommand(question)); opened = true }
                    Button("It's Finished") { flow.answer(.bool(true)) }.disabled(!opened)
                case .choice: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { text = question.initial }
    }
    private func submit() { if !text.isEmpty { flow.answer(.string(text), savePassword: save) } }
}
