import CommonCrypto
import Foundation

/// What the app keeps on the phone.
enum Store {
    private static let d = UserDefaults.standard
    static var install: String {
        if let i = d.string(forKey: "install") { return i }
        let i = UUID().uuidString.lowercased()
        d.set(i, forKey: "install")
        return i
    }
    static func prepare() {
        srand48(Int(Date().timeIntervalSince1970))
        if d.integer(forKey: "delivery") < 4 { d.set(4, forKey: "delivery") }
        // Receipts can be copied to a computer
        let dir = URL.documentsDirectory.appending(path: "Receipts")
        guard !FileManager.default.fileExists(atPath: dir.path()) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in 4101...4103 { try? Data("Marlpost receipt \(n)\nDelivery, standard\nPaid 4.90\n".utf8).write(to: dir.appending(path: "receipt-\(n).txt")) }
    }
    static var firstDelivery: Bool { (1...2).contains(d.integer(forKey: "delivery")) }

    static var parcels: [Parcel] {
        get { d.data(forKey: "parcels").flatMap { try? JSONDecoder().decode([Parcel].self, from: $0) } ?? [Parcel(id: "MP-2048-7731", title: "Walking boots", state: "Out for delivery", address: "Unit 4, 12 Quay Lane")] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "parcels") }
    }
    /// Recent searches, masked.
    static func remember(_ s: String) {
        let key = [UInt8](t("tideline-0419-qx").utf8), text = [UInt8](s.utf8)
        var out = [UInt8](repeating: 0, count: text.count + kCCBlockSizeAES128), n = 0
        guard CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding), key, key.count, nil, text, text.count, &out, out.count, &n) == kCCSuccess else { return }
        d.set(Data(out.prefix(n)), forKey: "recent")
    }
}
