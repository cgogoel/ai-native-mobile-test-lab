import Foundation

/// Text that the build writes in another form. tools/pack.py replaces t("...") with t("...", n).
@inline(never) func t(_ plain: String) -> String { plain }
@inline(never) func t(_ packed: String, _ k: Int) -> String {
    let b = [UInt8](Data(base64Encoded: packed) ?? Data())
    return String(decoding: b.enumerated().map { UInt8(truncatingIfNeeded: Int($1) ^ (k + $0 * 7)) }, as: UTF8.self)
}
