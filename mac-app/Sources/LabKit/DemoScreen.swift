import Foundation

/// A drawn stand-in for a phone's screen: a dark status bar, some rows, and a block that moves.
enum DemoScreen {
    static func png(width w: Int = 180, height h: Int = 390, tick: Int) -> Data {
        let palette: [UInt8] = [245, 246, 248, 40, 44, 52, 208, 212, 220, 70, 120, 210]
        var raw: [UInt8] = []; raw.reserveCapacity((w + 1) * h)
        let marker = 60 + (tick * 14) % 280
        for y in 0..<h {
            raw.append(0)
            for x in 0..<w {
                let row = y > 44 && y < 350 && (y - 44) % 34 > 12 && x > 14 && x < w - 14
                raw.append(y < 26 ? 1 : abs(y - marker) < 9 && x > 14 && x < 60 ? 3 : row ? 2 : 0)
            }
        }
        var z: [UInt8] = [0x78, 0x01], i = 0
        while i < raw.count {      // zlib, stored without compression
            let n = min(65535, raw.count - i)
            z += [i + n == raw.count ? 1 : 0, UInt8(n & 255), UInt8(n >> 8), UInt8(~n & 255), UInt8((~n >> 8) & 255)] + raw[i..<i + n]
            i += n
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for v in raw { a = (a + UInt32(v)) % 65521; b = (b + a) % 65521 }
        z += be(b << 16 | a)
        return ScreenFrames.png + chunk("IHDR", be(UInt32(w)) + be(UInt32(h)) + [8, 3, 0, 0, 0]) + chunk("PLTE", palette) + chunk("IDAT", z) + chunk("IEND", [])
    }
    private static func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
    private static func chunk(_ type: String, _ body: [UInt8]) -> Data {
        let t = Array(type.utf8) + body
        let crc = t.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) } ^ UInt32.max
        return Data(be(UInt32(body.count)) + t + be(crc))
    }
}
