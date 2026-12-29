import Foundation
import Observation

/// Still frames from a phone, about one a second. Read directly rather than through lab-mcp,
/// which saves every screenshot it takes into the run as evidence.
public enum ScreenFrames {
    public static func command(_ p: Phone) -> String? {
        if p.isAndroid { return "adb -s \(shellQuote(p.serial)) exec-out screencap -p" }
        guard let ip = p.ip, ip.range(of: "^[0-9.]+$", options: .regularExpression) != nil else { return nil }
        return "curl -s -m 20 http://\(ip):8100/screenshot"
    }
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    public static func decode(_ data: Data, _ p: Phone) -> Data? {
        if !p.isAndroid { return JSONValue.parse(data)?["value"]?.string.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) } }
        // Phones with two screens print a warning before the image
        return data.range(of: png).map { Data(data[$0.lowerBound...]) }
    }
    /// Width and height from the PNG header.
    public static func size(_ png: Data) -> (Int, Int)? {
        let b = [UInt8](png.prefix(24))
        guard b.count == 24, Data(b[0..<8]) == self.png else { return nil }
        func n(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        return (n(16), n(20))
    }
}

@MainActor @Observable public final class ScreenFeed {
    public private(set) var frame: Data?
    public private(set) var frames = 0
    public private(set) var problem: String?
    public private(set) var phone: Phone?
    private var loop: Task<Void, Never>?
    private var tools: LabTools?
    public init() {}

    public func start(_ p: Phone, _ transport: Transport) {
        stop()
        phone = p
        guard let command = ScreenFrames.command(p) else {
            problem = "Seeing an iPhone's screen needs it on the lab Wi-Fi."; return
        }
        loop = Task { [weak self] in
            do {
                let t = try await LabTools(transport)
                self?.tools = t
                if !p.isAndroid { try await t.need("start_wda", ["phone_name": .string(p.name)]) }
            } catch { self?.problem = error.localizedDescription }
            while !Task.isCancelled {
                let r = await transport.run(command, as: .lab, input: nil, timeout: 25)
                if Task.isCancelled { break }
                let f = await offMain { ScreenFrames.decode(r.data, p) }
                if Task.isCancelled { break }
                if let f { self?.frame = f; self?.frames += 1; self?.problem = nil }
                else { self?.problem = r.error.isEmpty ? "No picture. Is the phone on?" : String(r.error.suffix(200)) }
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }
    public func stop() {
        loop?.cancel(); loop = nil; frame = nil; problem = nil; phone = nil
        if let t = tools { Task { await t.close() } }
        tools = nil
    }

    private func act(_ tool: String, _ a: [String: JSONValue]) {
        guard let t = tools, let p = phone else { return }
        Task {
            do { try await t.need(tool, a.merging(["phone_name": .string(p.name)]) { x, _ in x }) }
            catch { problem = error.localizedDescription }
        }
    }
    /// `x` and `y` from 0 to 1 across the picture.
    public func tap(_ x: Double, _ y: Double) {
        guard let f = frame, let (w, h) = ScreenFrames.size(f) else { return }
        act("tap", ["x": .number((x * Double(w)).rounded()), "y": .number((y * Double(h)).rounded()), "units": .string("pixels")])
    }
    public func swipe(_ direction: String) { act("swipe", ["direction": .string(direction)]) }
    public func press(_ key: String) { act("press_key", ["key": .string(key)]) }
    public func type(_ text: String) { act("type_text", ["text": .string(text)]) }
}
