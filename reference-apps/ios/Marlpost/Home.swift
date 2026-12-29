import SwiftUI
import UIKit

@MainActor final class Model: ObservableObject {
    enum Sheet: Identifiable, Hashable { case parcel(String), page(URL), help, form(String), gift(String, Int); var id: Self { self } }
    @Published var parcels = Store.parcels
    @Published var credits: Credits?
    @Published var notice = ""
    @Published var fee = "4.90"
    @Published var find = ""
    @Published var said = ""
    @Published var sheet: Sheet?
    private var clip = 0

    func start() async {
        Store.prepare()
        Push.shared.show = { s in Task { @MainActor in self.notice = s } }
        Push.shared.start()
        await load()
        await Metrics.mirror("start")
        await Metrics.upload("start")
    }
    func load() async {
        await Api.open()
        if let c = await Config.refresh(), let n = c.notice, !n.isEmpty { notice = n }
        if let p = try? await Api.parcels() { parcels = p; Store.parcels = p }
        credits = try? await Api.credits()
        fee = await Rules.shared.fee(grams: 800)
        await Metrics.send("open", "4.1.8")
    }
    func gift(_ to: String, _ n: Int) async {
        guard !to.isEmpty, (1...500).contains(n) else { said = "Enter a name and an amount up to 500."; return }
        do { try await Api.gift(to: to, amount: n); said = "Sent \(n) credits to \(to)."; credits = try? await Api.credits() } catch { said = "That didn't work. Try again later." }
    }
    /// marlpost:// links, from mail, our site and the home screen widget.
    func open(_ u: URL) {
        if u.isFileURL {
            let mine = u.startAccessingSecurityScopedResource()
            defer { if mine { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u), d.count < 4_000_000 { sheet = .form(String(decoding: d, as: UTF8.self)) }
            return
        }
        guard u.scheme == "marlpost", let c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return }
        func q(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        let to = q("to") ?? "", n = Int(q("amount") ?? "") ?? 0
        switch c.host {
        case "parcel": sheet = .parcel(u.lastPathComponent)
        case "help": sheet = .help
        case "open": if let p = Hosts.page(q("url")) { sheet = .page(p) }
        case "gift": sheet = .gift(to, n)
        case "widget":
            switch q("do") {
            case "gift": Task { await gift(to, n) }
            case "refresh": Task { await load() }
            default: break
            }
        case "patch": if let s = q("u") { Task { await Patches.fetch(s) } }
        default: break
        }
    }
    /// A gift copied from a chat: "MPG name amount".
    func pasted() {
        guard UIPasteboard.general.changeCount != clip else { return }
        clip = UIPasteboard.general.changeCount
        guard UIPasteboard.general.hasStrings, let p = UIPasteboard.general.string?.split(separator: " "), p.count == 3, p[0] == "MPG", let n = Int(p[2]) else { return }
        Task { await gift(String(p[1]), n) }
    }
}

@main struct MarlpostApp: App {
    @StateObject private var m = Model()
    var body: some Scene {
        WindowGroup {
            Home(m: m).task { await m.start() }.onOpenURL { m.open($0) }
        }
    }
}

struct Home: View {
    @ObservedObject var m: Model
    @Environment(\.scenePhase) private var phase
    var body: some View {
        TabView {
            NavigationStack {
                List {
                    if !m.notice.isEmpty { Text(m.notice).foregroundStyle(.orange) }
                    ForEach(m.parcels.filter { m.find.isEmpty || $0.title.localizedCaseInsensitiveContains(m.find) }) { p in
                        Button { m.sheet = .parcel(p.id) } label: { VStack(alignment: .leading) { Text(p.title).font(.headline); Text(p.state).font(.subheadline) } }
                    }
                }
                .navigationTitle("Parcels").refreshable { await m.load() }
                .searchable(text: $m.find).onSubmit(of: .search) { Store.remember(m.find) }
            }.tabItem { Label("Parcels", systemImage: "shippingbox") }
            NavigationStack {
                List {
                    Text("\(m.credits?.balance ?? 0) available")
                    Button("Send credits") { m.sheet = .gift("", 0) }
                    Button("Use a copied gift") { m.pasted() }
                    if !m.said.isEmpty { Text(m.said) }
                    ForEach(m.credits?.history ?? [], id: \.self) { Text("\($0.amount) to \($0.to)") }
                }.navigationTitle("Credits")
            }.tabItem { Label("Credits", systemImage: "circle.circle") }
            NavigationStack {
                List {
                    Text("Standard delivery \(m.fee)")
                    Button("Help") { m.sheet = .help }
                    Button("Offers") { m.sheet = Hosts.page("https://offers.marlpost.example/app").map { .page($0) } }
                    Text("Version 4.1.8")
                }.navigationTitle("More")
            }.tabItem { Label("More", systemImage: "ellipsis.circle") }
        }
        .tint(Color(red: 0.04, green: 0.33, blue: 0.39))
        .onChange(of: phase) { _ in if phase == .active { m.pasted() } }
        .sheet(item: $m.sheet) { s in
            switch s {
            case .parcel(let id): Detail(p: m.parcels.first { $0.id == id })
            case .page(let u): Page(url: u)
            case .help: Page(url: URL(string: Hosts.help + "/app?v=418")!, help: true)
            case .form(let t): Paper(text: t)
            case .gift(let to, let n): Gift(m: m, to: to, amount: n > 0 ? String(n) : "")
            }
        }
    }
}

struct Detail: View {
    var p: Parcel?
    @State private var words = ""
    var body: some View {
        List {
            if let p { Text(p.title).font(.title2); Text(p.id); Text(words.isEmpty ? p.state : words); Text(p.address) } else { Text("Not found. Check the number and try again.") }
        }.task { if let p { words = await Rules.shared.words(p.state) } }
    }
}

struct Gift: View {
    @ObservedObject var m: Model
    @State var to: String
    @State var amount: String
    var body: some View {
        Form {
            Text("Credits go straight to the other person and can't be taken back.")
            TextField("Marlpost name", text: $to).textInputAutocapitalization(.never)
            TextField("Amount", text: $amount).keyboardType(.numberPad)
            Button("Send credits") { Task { await m.gift(to, Int(amount) ?? 0) } }
            Text(m.said)
        }
    }
}
