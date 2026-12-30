import SwiftUI
import UniformTypeIdentifiers
import LabKit

let skillTypes: [UTType] = [UTType(filenameExtension: "md") ?? .data, UTType(filenameExtension: "skill") ?? .data, .folder, .data]

/// Instructions you keep, so you don't type them for every test.
struct SkillsView: View {
    @Environment(AppModel.self) private var model
    @State private var shown: UUID?
    @State private var importing = false

    private var skill: Skill? { model.skill(shown) ?? model.skills.first }

    var body: some View {
        Group {
            if model.skills.isEmpty { empty } else {
                HSplitView {
                    VStack(spacing: 0) {
                        List(selection: Binding<UUID?>(get: { skill?.id }, set: { shown = $0 })) {
                            ForEach(model.skills) { s in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.name).font(.headline).lineLimit(1)
                                    Text(use(s)).font(.callout).foregroundStyle(.secondary)
                                }.padding(.vertical, 4).tag(s.id)
                            }
                        }
                        Divider()
                        HStack { Button("New") { new() }; Button("Import…") { importing = true }; Spacer() }.controlSize(.small).padding(10)
                    }.frame(minWidth: 220, idealWidth: 260, maxWidth: 340, maxHeight: .infinity)
                    if let s = skill { SkillEditor(skill: s).id(s.id).frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
        }
        .navigationTitle("Skills")
        .fileImporter(isPresented: $importing, allowedContentTypes: skillTypes, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { read(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in read(urls); return !urls.isEmpty }
    }
    private var empty: some View {
        VStack(spacing: 14) {
            ContentUnavailableView("No skills yet", systemImage: "book.closed",
                                   description: Text("A skill is a set of instructions you use again and again, for tests or for writing attack paths. Import a SKILL.md, a skill folder or a .skill file, or write one here."))
            HStack { Button("Import…") { importing = true }.buttonStyle(.borderedProminent); Button("New Skill") { new() } }
        }.padding(.bottom, 40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
    }
    private func use(_ s: Skill) -> String { s.forTests && s.forPaths ? "Tests and attack paths" : s.forTests ? "Tests" : s.forPaths ? "Attack paths" : "Not offered anywhere" }
    private func new() { let s = Skill(name: "New skill", text: "Say what the model should do, and in what order."); model.save(s); shown = s.id }
    private func read(_ urls: [URL]) { Task { if let id = await model.importSkills(urls) { shown = id } } }
}

struct SkillEditor: View {
    @Environment(AppModel.self) private var model
    @State var skill: Skill
    @State private var removing = false
    private var isSaved: Bool { model.skill(skill.id).map { $0.name == skill.name && $0.about == skill.about && $0.text == skill.text } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name", text: $skill.name).textFieldStyle(.roundedBorder).font(.title3)
            TextField("What it's for", text: $skill.about, prompt: Text("What it's for (optional)")).textFieldStyle(.roundedBorder)
            HStack(spacing: 18) {
                Text("Offer it for").foregroundStyle(.secondary)
                Toggle("Tests", isOn: use(\.forTests))
                Toggle("Attack paths", isOn: use(\.forPaths))
            }
            TextEditor(text: $skill.text).font(.system(.body, design: .monospaced)).padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
            if !skill.files.isEmpty { Text("Sent with it: " + skill.files.map(\.path).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            if !skill.skipped.isEmpty { Problem("Not sent, because the model can't run or read them here: " + skill.skipped.prefix(8).joined(separator: ", ") + (skill.skipped.count > 8 ? " and \(skill.skipped.count - 8) more" : "")) }
            HStack {
                Text("Skills stay on this Mac, and go only to the model that uses them. They can't lift the lab's limits.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Remove…") { removing = true }
                Button("Save") { model.save(skill) }.buttonStyle(.borderedProminent).disabled(isSaved || skill.name.isEmpty || skill.text.isEmpty)
            }
        }
        .padding(20).background(Color.page)
        .confirmationDialog("Remove \(skill.name)?", isPresented: $removing) {
            Button("Remove", role: .destructive) { model.remove(skill) }
        } message: { Text("Tests that used it stay in Results.") }
    }
    /// Saved at once, without the text that may still be being edited.
    private func use(_ k: WritableKeyPath<Skill, Bool>) -> Binding<Bool> {
        Binding(get: { skill[keyPath: k] }, set: { v in
            skill[keyPath: k] = v
            if var s = model.skill(skill.id) { s[keyPath: k] = v; model.save(s) }
        })
    }
}

struct SkillPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var skill: Skill?
    let forPaths: Bool
    private var offered: [Skill] { model.skills.filter { forPaths ? $0.forPaths : $0.forTests } }
    /// Set up for something else, but still yours to choose.
    private var others: [Skill] { model.skills.filter { forPaths ? !$0.forPaths : !$0.forTests } }
    var body: some View {
        Picker("Skill", selection: Binding<UUID?>(get: { skill?.id }, set: { skill = model.skill($0) })) {
            Text("None").tag(UUID?.none)
            ForEach(offered) { Text($0.name).tag(UUID?.some($0.id)) }
            if !others.isEmpty { Section(forPaths ? "For tests" : "For attack paths") { ForEach(others) { Text($0.name).tag(UUID?.some($0.id)) } } }
        }
    }
}
