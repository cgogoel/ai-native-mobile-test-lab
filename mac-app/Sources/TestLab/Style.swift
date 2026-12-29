import SwiftUI
import LabKit

/// The few pieces every page is built from, so they look alike.
extension Color {
    static let lab = Color(red: 0.23, green: 0.42, blue: 0.86)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let page = Color(nsColor: .windowBackgroundColor)
}

struct Card<Content: View>: View {
    var title: String?
    var icon: String?
    @ViewBuilder var content: Content
    init(_ title: String? = nil, icon: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.icon = icon; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                HStack(spacing: 8) {
                    if let icon { Image(systemName: icon).foregroundStyle(Color.lab) }
                    Text(title).font(.headline)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.18)))
    }
}

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text).font(.caption.weight(.medium)).lineLimit(1).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.13)))
    }
}

struct Meter: View {
    let label: String
    let value: Double   // 0 to 1
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(text).monospacedDigit() }.font(.callout)
            ProgressView(value: min(max(value, 0), 1)).tint(value > 0.9 ? Color.red : value > 0.75 ? Color.orange : Color.lab)
        }
    }
}

struct Problem: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).textSelection(.enabled) }
}

extension Finding.Severity { var color: Color { switch self { case .high: return .red; case .medium: return .orange; case .low: return .yellow; case .info: return .secondary } } }
extension Verdict { var color: Color { switch self { case .validated: return .red; case .partial: return .orange; case .notReproduced: return .green; case .inconclusive: return .blue; case .notTested: return .secondary } } }
extension Job.State {
    var title: String { switch self { case .running: return "Running"; case .done: return "Done"; case .stopped: return "Stopped"; case .failed: return "Problem" } }
    var color: Color { switch self { case .running: return .lab; case .done: return .green; case .stopped: return .secondary; case .failed: return .orange } }
}
extension LiveRun.Phase { var color: Color { switch self { case .starting, .finishing: return .orange; case .running: return .lab; case .done: return .green } } }

struct Elapsed: View {
    let from: Date
    let to: Date?
    var body: some View {
        TimelineView(.periodic(from: from, by: 1)) { t in
            Text(Self.text((to ?? t.date).timeIntervalSince(from))).monospacedDigit().foregroundStyle(.secondary)
        }
    }
    static func text(_ s: TimeInterval) -> String { let s = max(0, Int(s)); return String(format: "%d:%02d", s / 60, s % 60) }
}
