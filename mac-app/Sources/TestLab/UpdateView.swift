import SwiftUI
import LabKit

/// In the sidebar when there's a newer version of the app.
struct UpdateNotice: View {
    @Environment(AppUpdate.self) private var update
    var body: some View {
        if case .available(let r) = update.state {
            VStack(alignment: .leading, spacing: 6) {
                Text("Test Lab \(r.version.text) is available").font(.callout)
                Button("Update…") { update.showing = true }.controlSize(.small)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.lab.opacity(0.12)))
        }
    }
}

struct UpdateSheet: View {
    @Environment(AppUpdate.self) private var update
    /// Tests running now, which an update would cut off.
    let testing: Bool

    var body: some View {
        @Bindable var update = update
        VStack(alignment: .leading, spacing: 14) {
            Text("Test Lab updates").font(.title3).bold()
            Text("This is version \(update.current).").foregroundStyle(.secondary)
            if !update.canInstall {
                Text("This copy was built without the key that proves an update is genuine, so it can't update itself. Get new versions from GitHub.")
            } else {
                switch update.state {
                case .idle: Text("Press Check Now to look for a newer version.")
                case .checking: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking GitHub…") }
                case .latest: Label("You have the latest version.", systemImage: "checkmark.circle")
                case .working(let s): HStack(spacing: 8) { ProgressView().controlSize(.small); Text(s) }
                case .failed(let s): Problem(s)
                case .available(let r):
                    Text("Version \(r.version.text) is available").font(.headline)
                    if !r.notes.isEmpty { ScrollView { MarkdownView(r.notes).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 220) }
                    Text(testing ? "A test is running. You can update once it has finished." : "The app closes, updates and opens again. Your settings, runs and skills stay.").font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Check once a day", isOn: $update.automatic)
            }
            HStack {
                if let r = update.release { Link("Open on GitHub", destination: r.page) } else { Link("Open on GitHub", destination: URL(string: "https://github.com/cgogoel/ai-native-mobile-test-lab/releases")!) }
                Spacer()
                Button("Close") { update.showing = false }.disabled(isWorking)
                if update.canInstall {
                    if case .available = update.state { Button("Update and Restart") { Task { await update.install() } }.buttonStyle(.borderedProminent).disabled(testing) }
                    else { Button("Check Now") { Task { await update.check(asked: true) } }.disabled(isWorking || update.state == .checking) }
                }
            }
        }.padding(20).frame(width: 480)
    }
    private var isWorking: Bool { if case .working = update.state { return true }; return false }
}
