// The key that proves an update of Test Lab is genuine. Run by new-update-key.sh and by the release workflow, on a Mac:
//   swift update-key.swift new                                  prints a new private key, then its public half
//   TL_UPDATE_KEY=... swift update-key.swift sign VERSION ZIP   prints the proof that goes next to the zip
//   TL_UPDATE_KEY=... swift update-key.swift public             prints the public half
import CryptoKit
import Foundation

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
let a = CommandLine.arguments
func key() -> Curve25519.Signing.PrivateKey {
    let e = (ProcessInfo.processInfo.environment["TL_UPDATE_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let d = Data(base64Encoded: e), let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else { fail("TL_UPDATE_KEY isn't set, or isn't a key.") }
    return k
}
switch a.count > 1 ? a[1] : "" {
case "new":
    let k = Curve25519.Signing.PrivateKey()
    print(k.rawRepresentation.base64EncodedString()); print(k.publicKey.rawRepresentation.base64EncodedString())
case "public": print(key().publicKey.rawRepresentation.base64EncodedString())
case "sign" where a.count == 4:
    guard let zip = FileManager.default.contents(atPath: a[3]) else { fail("Can't read \(a[3]).") }
    let sum = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
    // The same words as Updater.message
    guard let s = try? key().signature(for: Data("test-lab-update\n\(a[2])\n\(sum)\n".utf8)) else { fail("Signing failed.") }
    print("{\"version\":\"\(a[2])\",\"sha256\":\"\(sum)\",\"signature\":\"\(s.base64EncodedString())\"}")
default: fail("usage: swift update-key.swift new | public | sign VERSION ZIP")
}
