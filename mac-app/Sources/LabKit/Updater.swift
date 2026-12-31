import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// 1.2.10 is newer than 1.2.9.
public struct AppVersion: Comparable, Equatable, Sendable {
    let parts: [Int]
    public let text: String
    public init?(_ s: String) {
        let t = s.hasPrefix("v") ? String(s.dropFirst()) : s, p = t.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...4).contains(p.count), !p.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
        parts = p.map { $0! }; text = t
    }
    public static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }
    public static func < (a: Self, b: Self) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}

/// A newer version of this app, published on GitHub.
public struct AppRelease: Equatable, Sendable {
    public var version: AppVersion, notes: String, page: URL
    var zip: URL, proof: URL, size: Int

    /// Reads GitHub's answer about the latest release. nil when it isn't one this app can install.
    static func read(_ d: Data) -> AppRelease? {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], j["draft"] as? Bool != true, j["prerelease"] as? Bool != true,
              let tag = j["tag_name"] as? String, let v = AppVersion(tag), let page = (j["html_url"] as? String).flatMap({ URL(string: $0) }) else { return nil }
        let assets = (j["assets"] as? [[String: Any]] ?? [])
        func asset(_ n: String) -> (URL, Int)? {
            guard let a = assets.first(where: { $0["name"] as? String == n }), let u = (a["browser_download_url"] as? String).flatMap({ URL(string: $0) }), u.scheme == "https", u.host == "github.com" else { return nil }
            return (u, a["size"] as? Int ?? 0)
        }
        guard let zip = asset("Test-Lab.zip"), let proof = asset("Test-Lab.zip.json") else { return nil }
        return AppRelease(version: v, notes: j["body"] as? String ?? "", page: page, zip: zip.0, proof: proof.0, size: zip.1)
    }
}

/// Finds, checks and installs a newer version of the app. What it installs has to be signed with the key whose public half came
/// with the running copy, so a changed download, or someone else's release, is refused.
public struct Updater: Sendable {
    public static let latest = URL(string: "https://api.github.com/repos/cgogoel/ai-native-mobile-test-lab/releases/latest")!
    /// Bigger than the app will ever be.
    static let most = 300_000_000
    public var app: URL, current: AppVersion, bundleID: String, key: Data
    var fetch: @Sendable (URL, Int) async throws -> Data
    /// (signature, message, public key)
    var verify: @Sendable (Data, Data, Data) -> Bool
    var hash: @Sendable (Data) -> String
    /// What's wrong with an unpacked app, if anything: macOS's own look at its signature.
    var inspect: @Sendable (URL) async -> String? = { _ in nil }

    public init?(app: URL, info: [String: Any]) {
        guard app.pathExtension == "app", let v = (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init), let id = info["CFBundleIdentifier"] as? String,
              let k = (info["TLUpdateKey"] as? String).flatMap({ Data(base64Encoded: $0) }), k.count == 32 else { return nil }
        self.init(app: app, current: v, bundleID: id, key: k, fetch: Self.download, verify: Self.signed, hash: Self.sha256)
        #if os(macOS)
        inspect = { u in
            let c = await runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", u.path], timeout: 60)
            return c.ok ? nil : String(c.error.suffix(200))
        }
        #endif
    }
    init(app: URL, current: AppVersion, bundleID: String, key: Data, fetch: @escaping @Sendable (URL, Int) async throws -> Data, verify: @escaping @Sendable (Data, Data, Data) -> Bool, hash: @escaping @Sendable (Data) -> String) {
        self.app = app; self.current = current; self.bundleID = bundleID; self.key = key; self.fetch = fetch; self.verify = verify; self.hash = hash
    }

    /// The version is part of what's signed, so an old release can't be passed off as a new one.
    static func message(version: String, sha256: String) -> Data { Data("test-lab-update\n\(version)\n\(sha256.lowercased())\n".utf8) }

    /// nil when this is the latest.
    public func check() async throws -> AppRelease? {
        let d: Data
        do { d = try await fetch(Self.latest, 2_000_000) } catch let e as LabError where e.message.contains("404") { return nil }   // nothing published yet
        guard let r = AppRelease.read(d) else { return nil }
        return r.version > current ? r : nil
    }

    /// Downloads and checks a release, and returns the unpacked app, in a folder beside the running one.
    public func prepare(_ r: AppRelease) async throws -> URL {
        let files = FileManager.default, parent = app.deletingLastPathComponent()
        guard !app.path.contains("/AppTranslocation/") else { throw LabError("macOS runs this copy from a temporary place. Move Test Lab to your Applications folder, open it from there, and update again.") }
        guard files.isWritableFile(atPath: parent.path) else { throw LabError("Test Lab can't change \(parent.path). Move the app somewhere you can write, such as Applications in your home folder, or install the update by hand from GitHub.") }
        guard r.version > current else { throw LabError("\(r.version.text) isn't newer than this version.") }
        guard let proof = (try? JSONSerialization.jsonObject(with: await fetch(r.proof, 20_000))) as? [String: Any], let version = proof["version"] as? String, let sum = proof["sha256"] as? String,
              let signature = (proof["signature"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw LabError("The update's signature couldn't be read, so it wasn't installed.") }
        guard version == r.version.text, verify(signature, Self.message(version: version, sha256: sum), key) else { throw LabError("The update isn't signed with this app's key, so it wasn't installed.") }
        let zip = try await fetch(r.zip, Self.most)
        guard hash(zip).lowercased() == sum.lowercased() else { throw LabError("The download doesn't match its signature, so it wasn't installed. Try again.") }
        let work = parent.appendingPathComponent(".test-lab-update-" + UUID().uuidString.prefix(8))
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let z = work.appendingPathComponent("update.zip"); try zip.write(to: z)
            let u = await runProcess(Self.unpack.0, Self.unpack.1 + [z.path] + Self.unpack.2 + [work.path], timeout: 120)
            guard u.ok, let new = try files.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else { throw LabError("The update couldn't be unpacked.") }
            let info = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: new.appendingPathComponent("Contents/Info.plist")), format: nil)) as? [String: Any]
            guard info?["CFBundleIdentifier"] as? String == bundleID, info?["CFBundleShortVersionString"] as? String == version else { throw LabError("The update holds a different app than expected, so it wasn't installed.") }
            if let wrong = await inspect(new) { throw LabError("The update is damaged: \(wrong)") }
            try? files.removeItem(at: z)
            return new
        } catch { try? files.removeItem(at: work); throw error }
    }
    /// Puts the new app where the running one is. The old one is only gone once the new one is there.
    public func install(_ new: URL) throws {
        let files = FileManager.default, work = new.deletingLastPathComponent(), old = work.appendingPathComponent("previous.app")
        defer { try? files.removeItem(at: work) }
        try files.moveItem(at: app, to: old)
        do { try files.moveItem(at: new, to: app) } catch { try? files.moveItem(at: old, to: app); throw LabError("The update couldn't be put in place, so nothing was changed.") }
    }
    /// Opens the app again once this process has ended.
    public func reopen() throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        // Whoever started this process may wait for its output to end, so the helper mustn't hold on to it
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
    }

    #if os(macOS)
    static let unpack = ("/usr/bin/ditto", ["-x", "-k"], [String]())
    #else
    static let unpack = ("/usr/bin/unzip", ["-q"], ["-d"])
    #endif
    static let download: @Sendable (URL, Int) async throws -> Data = { u, most in
        var q = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60); q.setValue("TestLab", forHTTPHeaderField: "User-Agent")
        let (d, r): (Data, URLResponse)
        // The time allowed above is between two pieces. This one is for all of it
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForResource = 900
        let session = URLSession(configuration: c); defer { session.finishTasksAndInvalidate() }
        do { (d, r) = try await session.data(for: q) } catch { throw LabError("GitHub couldn't be reached: \(error.localizedDescription)") }
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw LabError(code == 403 || code == 429 ? "GitHub is limiting requests from this network. Try again in an hour." : "GitHub answered with \(code).") }
        guard d.count <= most else { throw LabError("The download is larger than it should be.") }
        return d
    }
    #if canImport(CryptoKit)
    static let signed: @Sendable (Data, Data, Data) -> Bool = { s, m, k in (try? Curve25519.Signing.PublicKey(rawRepresentation: k))?.isValidSignature(s, for: m) ?? false }
    static let sha256: @Sendable (Data) -> String = { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
    #else
    static let signed: @Sendable (Data, Data, Data) -> Bool = { _, _, _ in false }
    static let sha256: @Sendable (Data) -> String = { _ in "" }
    #endif
}

/// Looks for a new version once a day, and installs it when asked.
@MainActor @Observable public final class AppUpdate {
    public enum State: Equatable { case idle, checking, latest, available(AppRelease), working(String), failed(String) }
    public private(set) var state = State.idle
    public private(set) var release: AppRelease?
    public let current: String
    public var automatic: Bool { didSet { settings.set(!automatic, forKey: "noAppUpdateChecks") } }
    /// Shown in its own window.
    public var showing = false
    /// This copy can install updates itself. One built without the key can't.
    public var canInstall: Bool { updater != nil }
    @ObservationIgnored private let updater: Updater?
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let quit: @MainActor () -> Void

    public init(updater: Updater?, current: String, settings: UserDefaults = .standard, quit: @escaping @MainActor () -> Void) {
        self.updater = updater; self.current = current; self.settings = settings; self.quit = quit
        automatic = !settings.bool(forKey: "noAppUpdateChecks")
    }
    /// `asked`: someone pressed the button, so say how it went.
    public func check(asked: Bool) async {
        if asked { showing = true }
        guard let updater else { return }
        if case .working = state { return }
        if !asked {
            guard automatic, Date().timeIntervalSince1970 - settings.double(forKey: "appUpdateChecked") > 86_000 else { return }
        }
        state = .checking
        do {
            release = try await updater.check()
            settings.set(Date().timeIntervalSince1970, forKey: "appUpdateChecked")
            state = release.map(State.available) ?? .latest
        } catch { state = asked ? .failed(error.localizedDescription) : .idle }
    }
    /// Downloads, checks, swaps and opens the new version. The app closes at the end.
    public func install() async {
        guard let updater, let r = release else { return }
        state = .working("Downloading \(r.version.text)…")
        do {
            let new = try await updater.prepare(r)
            state = .working("Installing…")
            try updater.install(new)
            try updater.reopen()
            state = .working("Restarting…")
            // macOS doesn't let an app quit while a sheet is open, and this one shows the update
            showing = false; try? await Task.sleep(nanoseconds: 500_000_000)
            quit()
        } catch { state = .failed(error.localizedDescription) }
    }
}
