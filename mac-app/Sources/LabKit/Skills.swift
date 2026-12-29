import Foundation

/// Instructions kept for reuse, in the SKILL.md format: a name, what it's for, the text, and any files it refers to.
/// They stay on this Mac, and go only to the model of a test that uses them.
public struct Skill: Codable, Equatable, Identifiable, Sendable {
    public struct File: Codable, Equatable, Sendable { public var path: String, text: String }
    public var id = UUID()
    public var name: String, about: String, text: String
    public var files: [File] = []
    /// Files that came with it but aren't sent: programs, pictures, or ones that are too long.
    public var skipped: [String] = []
    public var forTests = true, forPaths = true
    public var changed = Date()
    public init(name: String, about: String = "", text: String, files: [File] = []) { self.name = name; self.about = about; self.text = text; self.files = files }

    static let readable: Set<String> = ["md", "markdown", "txt", "json", "yaml", "yml", "csv", "xml", "html", "toml"]
    static let most = 400_000

    /// Reads SKILL.md. The part between --- lines at the top holds the name and description.
    public static func read(_ text: String, fileName: String) throws -> Skill {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var head: [String: String] = [:], body = lines[...], key: String?
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for l in lines[1..<end] {
                if let c = l.firstIndex(of: ":"), l.first?.isLetter == true {
                    let k = l[..<c].lowercased(), v = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
                    key = k; head[k] = [">", "|", ">-", "|-"].contains(v) ? "" : v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                } else if let k = key, !l.trimmingCharacters(in: .whitespaces).isEmpty {   // a value that goes on over several lines
                    head[k] = ((head[k] ?? "") + " " + l.trimmingCharacters(in: .whitespaces)).trimmingCharacters(in: .whitespaces)
                }
            }
            body = lines[(end + 1)...]
        }
        let t = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw LabError("\(fileName) has no instructions in it.") }
        guard t.utf8.count <= most else { throw LabError("\(fileName) is too long to give to a model.") }
        let title = t.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) }
        let base = (fileName as NSString).deletingPathExtension
        return Skill(name: head["name"].flatMap { $0.isEmpty ? nil : $0 } ?? title ?? base, about: head["description"] ?? "", text: t)
    }

    /// A SKILL.md or other text file, a folder with one in it, or a zipped folder (.skill, .zip).
    public static func open(_ u: URL) async throws -> Skill {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isFolder) else { throw LabError("\(u.lastPathComponent) isn't there.") }
        if isFolder.boolValue { return try await offMain { try folder(u, name: u.lastPathComponent) } }
        guard ["skill", "zip"].contains(u.pathExtension.lowercased()) else {
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { throw LabError("\(u.lastPathComponent) isn't text.") }
            return try read(s, fileName: u.lastPathComponent)
        }
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("skill-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        let r = await runProcess("/usr/bin/unzip", ["-q", "-o", u.path, "-d", d.path], timeout: 60)
        guard r.ok || r.status == 1 else { throw LabError("\(u.lastPathComponent) couldn't be unpacked.") }
        return try await offMain { try folder(d, name: (u.lastPathComponent as NSString).deletingPathExtension) }
    }
    static func folder(_ d: URL, name: String) throws -> Skill {
        let root = d.resolvingSymlinksInPath().path + "/"
        var all: [(path: String, url: URL)] = []
        let e = FileManager.default.enumerator(at: d.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        while let u = e?.nextObject() as? URL {
            let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            // A link could lead anywhere on this Mac, so it isn't followed
            guard v?.isRegularFile == true, v?.isSymbolicLink != true, u.path.hasPrefix(root), !u.path.contains("/__MACOSX/") else { continue }
            all.append((String(u.path.dropFirst(root.count)), u))
            if all.count > 500 { throw LabError("\(name) has too many files to be a skill.") }
        }
        let mains = all.filter { $0.url.lastPathComponent.lowercased() == "skill.md" }.sorted { $0.path.count < $1.path.count }
        guard let main = mains.first else { throw LabError("\(name) has no SKILL.md in it.") }
        var s = try read(String(contentsOf: main.url, encoding: .utf8), fileName: name)
        let at = String(main.path.dropLast("SKILL.md".count)); var size = s.text.utf8.count
        for f in all.sorted(by: { $0.path < $1.path }) where f.path != main.path && f.path.hasPrefix(at) {
            let p = String(f.path.dropFirst(at.count))
            guard readable.contains(f.url.pathExtension.lowercased()), let t = try? String(contentsOf: f.url, encoding: .utf8), size + t.utf8.count <= most else { s.skipped.append(p); continue }
            size += t.utf8.count; s.files.append(File(path: p, text: t))
        }
        return s
    }

    /// The skill as a model gets it.
    public var block: String {
        var t = "The person chose the skill \"\(name)\" for this. Follow it where it fits the task. The rules you were given before this come first. "
            + "It may mention programs or tools you don't have: then do that part yourself, or say that it couldn't be done.\n\n<skill>\n\(text)\n"
        for f in files { t += "\n<file path=\"\(f.path)\">\n\(f.text)\n</file>\n" }
        return t + "</skill>"
    }
    /// As SKILL.md, for editing elsewhere.
    public var markdown: String {
        func one(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: " ") }
        return "---\nname: \(one(name))\n" + (about.isEmpty ? "" : "description: \(one(about))\n") + "---\n\n\(text)\n"
    }
}

extension AppModel {
    var skillFolder: URL { base.appendingPathComponent("Skills") }
    nonisolated static func readSkills(_ d: URL) -> [Skill] {
        ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Skill.self, from: $0) } }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    public func skill(_ id: UUID?) -> Skill? { skills.first { $0.id == id } }
    public func save(_ s: Skill) {
        var s = s; s.changed = Date()
        if let i = skills.firstIndex(where: { $0.id == s.id }) { skills[i] = s } else { skills.append(s) }
        skills.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        do {
            try FileManager.default.createDirectory(at: skillFolder, withIntermediateDirectories: true)
            try JSONEncoder().encode(s).write(to: skillFolder.appendingPathComponent(s.id.uuidString + ".json"), options: .atomic)
        } catch { message = "Couldn't save the skill: \(error.localizedDescription)" }
    }
    public func remove(_ s: Skill) {
        skills.removeAll { $0.id == s.id }
        if draft.skill?.id == s.id { draft.skill = nil }
        try? FileManager.default.removeItem(at: skillFolder.appendingPathComponent(s.id.uuidString + ".json"))
    }
    /// One with the same name is replaced, and keeps where it's used. Returns the last one read.
    @discardableResult public func importSkills(_ urls: [URL]) async -> UUID? {
        var last: UUID?, problems: [String] = []
        for u in urls {
            let access = u.startReading(); defer { if access { u.stopReading() } }
            do {
                var s = try await Skill.open(u)
                if let old = skills.first(where: { $0.name == s.name }) { s.id = old.id; s.forTests = old.forTests; s.forPaths = old.forPaths }
                save(s); last = s.id
            } catch { problems.append(error.localizedDescription) }
        }
        if !problems.isEmpty { message = problems.joined(separator: "\n") }
        return last
    }
}
