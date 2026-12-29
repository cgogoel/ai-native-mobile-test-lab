import SwiftUI
import LabKit

/// Every test that's going on, one per phone. They carry on whatever page you're on.
struct RunningView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav

    var body: some View {
        @Bindable var nav = nav
        if model.active.isEmpty {
            VStack(spacing: 14) {
                ContentUnavailableView("No tests running", systemImage: "waveform.path.ecg", description: Text("Tests you start appear here. You can run one on each phone at the same time."))
                Button("New Test") { nav.page = .test }
            }.padding(.bottom, 60).frame(maxWidth: .infinity, maxHeight: .infinity).navigationTitle("Running Tests")
        } else {
            HSplitView {
                List(model.active, selection: $nav.run) { r in RunRow(run: r).tag(r.id) }
                    .frame(minWidth: 210, idealWidth: 240, maxWidth: 320, maxHeight: .infinity)
                if let r = model.active.first(where: { $0.id == nav.run }) ?? model.active.first {
                    LiveRunView(run: r).id(r.id).frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
                }
            }.navigationTitle("Running Tests")
        }
    }
}

struct RunRow: View {
    let run: LiveRun
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(run.record.label).font(.headline).lineLimit(1); Spacer(); if run.phase != .done { ProgressView().controlSize(.small) } }
            Text("\(run.record.phone) · \(run.record.driver)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            HStack { Pill(text: run.phase.rawValue, color: run.phase.color); Elapsed(from: run.record.started, to: run.record.ended).font(.callout) }
        }.padding(.vertical, 5)
    }
}

struct LiveRunView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    let run: LiveRun

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.record.label).font(.title3).bold().lineLimit(1)
                    Text([run.record.kind.title, run.record.app, run.record.phone].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Pill(text: run.stopRequested && run.phase != .done ? "Stopping" : run.phase.rawValue, color: run.phase.color)
                Elapsed(from: run.record.started, to: run.record.ended)
                if run.phase == .done {
                    Button("Dismiss") { model.dismiss(run) }
                    Button("Open Results") { model.dismiss(run); nav.page = .results }.buttonStyle(.borderedProminent)
                } else { Button("Stop", role: .destructive) { model.stop(run) }.disabled(run.stopRequested || run.phase == .finishing) }
            }.padding(14)
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    TranscriptView(items: run.transcript, writing: run.writing, working: run.phase == .running && run.record.driver != "You", follow: true)
                    if run.phase == .done {
                        Divider()
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                if let p = run.record.problem { Problem(p) }
                                ForEach(run.record.outcomes) { OutcomeRow(outcome: $0) }
                                Text("Saved to Results.").foregroundStyle(.secondary)
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 220)
                    }
                }.frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                if run.phase != .done, let p = model.phones.first(where: { $0.name == run.record.phone }) {
                    VStack {
                        if run.phase == .running { PhoneScreen(phone: p) }
                        else { Text(run.phase == .starting ? "The screen appears once the capture is running." : "Saving and analysing the capture.").foregroundStyle(.secondary) }
                    }.padding().frame(minWidth: 280, idealWidth: 340, maxWidth: 460, maxHeight: .infinity)
                }
            }
        }
    }
}

struct TranscriptView: View {
    let items: [TranscriptItem]
    /// What the model is writing at this moment.
    let writing: LiveText?
    var working = false
    var follow = false
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { TranscriptRow(item: $0).id($0.id) }
                    if working { WritingRow(writing: writing) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: items.count) { if follow { withAnimation { scroll.scrollTo("end", anchor: .bottom) } } }
            .onChange(of: writing?.text) { if follow, working { scroll.scrollTo("end", anchor: .bottom) } }
        }
    }
}

struct WritingRow: View {
    let writing: LiveText?
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView().controlSize(.small)
            Text((writing?.text).flatMap { $0.isEmpty ? nil : $0 } ?? "Thinking…").foregroundStyle(.secondary).textSelection(.enabled)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 8).fill(Color.lab.opacity(0.07)))
    }
}
