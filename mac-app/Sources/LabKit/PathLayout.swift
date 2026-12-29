import Foundation

/// Where each part of an attack graph goes: attackers on the left, objectives on the right, and long
/// arrows led past the boxes between them. The window only has to draw it.
public struct PathLayout: Equatable, Sendable {
    public struct Point: Equatable, Sendable { public var x: Double, y: Double }
    public struct Box: Equatable, Identifiable, Sendable { public var id: String; public var x: Double, y: Double }   // its centre
    public struct Line: Equatable, Identifiable, Sendable { public var id: String; public var points: [Point] }
    public static let box = (width: 184.0, height: 74.0), gap = (x: 78.0, y: 22.0), margin = 26.0
    static let lane = 26.0   // the room a passing arrow takes
    public private(set) var boxes: [Box] = [], lines: [Line] = []
    public private(set) var width = 0.0, height = 0.0

    public init(_ m: AttackMap, only: Set<String>? = nil) {
        let nodes = m.nodes.filter { only?.contains($0.id) ?? true }, ids = Set(nodes.map(\.id))
        guard !nodes.isEmpty else { return }
        // Arrows that would close a circle are drawn, but don't decide the order
        var state: [String: Int] = [:], back: Set<String> = []
        let edges = m.edges.filter { ids.contains($0.from) && ids.contains($0.to) }, out = Dictionary(grouping: edges, by: \.from)
        func visit(_ n: String) {
            state[n] = 1
            for e in out[n] ?? [] { if state[e.to] == 1 { back.insert(e.id) } else if state[e.to] == nil { visit(e.to) } }
            state[n] = 2
        }
        for n in nodes where state[n.id] == nil { visit(n.id) }
        let forward = edges.filter { !back.contains($0.id) }
        var column = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.kind == .entry ? 0 : 1) }), moved = true, rounds = 0
        while moved, rounds <= nodes.count {
            moved = false; rounds += 1
            for e in forward where column[e.to]! <= column[e.from]! { column[e.to] = column[e.from]! + 1; moved = true }
        }
        let last = max(column.values.max() ?? 0, 1)
        for n in nodes where n.kind == .goal { column[n.id] = last }

        // Parts that no arrow connects are laid out one below the other
        var part: [String: String] = [:]
        func root(_ n: String) -> String { var n = n; while let p = part[n], p != n { n = p }; return n }
        for n in nodes { part[n.id] = n.id }
        for e in edges { part[root(e.to)] = root(e.from) }
        var order: [String] = []
        for n in nodes where !order.contains(root(n.id)) { order.append(root(n.id)) }
        var top = Self.margin
        for r in order {
            let mine = nodes.filter { root($0.id) == r }
            top += place(mine, edges.filter { root($0.from) == r }, column, last, top) + Self.gap.y
        }
        width = Self.margin * 2 + Self.box.width + Double(last) * (Self.box.width + Self.gap.x); height = top - Self.gap.y + Self.margin
        let at = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, $0) })
        boxes.sort { at[$0.id]! < at[$1.id]! }
    }

    /// Lays out one connected part below `y0`, and returns its height.
    private mutating func place(_ nodes: [AttackMap.Node], _ edges: [AttackMap.Edge], _ column: [String: Int], _ last: Int, _ y0: Double) -> Double {
        let ids = Set(nodes.map(\.id))
        // A long arrow gets a place in every column it passes
        var rows = Array(repeating: [String](), count: last + 1), chains: [(id: String, stops: [String])] = []
        for n in nodes { rows[column[n.id]!].append(n.id) }
        for e in edges {
            let a = column[e.from]!, b = column[e.to]!
            var stops = [e.from]
            if b > a + 1 { for c in (a + 1)..<b { let p = "\(e.id)|\(c)"; rows[c].append(p); stops.append(p) } }
            chains.append((e.id, stops + [e.to]))
        }
        var near: [String: [String]] = [:]
        for c in chains { for (a, b) in zip(c.stops, c.stops.dropFirst()) { near[a, default: []].append(b); near[b, default: []].append(a) } }
        var place: [String: Double] = [:]
        func size(_ id: String) -> Double { ids.contains(id) ? Self.box.height : Self.lane }
        /// Stacks a column as close to where its members want to be as the boxes allow.
        func stack(_ c: Int, _ want: [String: Double]) {
            var top = -Double.infinity
            var at: [Double] = rows[c].map { id in let y = max(want[id] ?? place[id] ?? 0, top + size(id) / 2); top = y + size(id) / 2 + Self.gap.y; return y }
            // Pushing down only would let the column sink, so half of the shift is taken back
            let shift = zip(rows[c], at).reduce(0.0) { $0 + $1.1 - (want[$1.0] ?? place[$1.0] ?? $1.1) } / Double(max(at.count, 1))
            at = at.map { $0 - shift }
            for (id, y) in zip(rows[c], at) { place[id] = y }
        }
        for c in rows.indices { stack(c, Dictionary(uniqueKeysWithValues: rows[c].enumerated().map { ($1, Double($0) * 90) })) }
        func crossings() -> Int {
            var n = 0
            for c in rows.indices.dropLast() {
                let l = Dictionary(uniqueKeysWithValues: rows[c].enumerated().map { ($1, $0) }), r = Dictionary(uniqueKeysWithValues: rows[c + 1].enumerated().map { ($1, $0) })
                let e = chains.flatMap { zip($0.stops, $0.stops.dropFirst()) }.compactMap { a, b in l[a].flatMap { x in r[b].map { (x, $0) } } }
                for i in e.indices { for j in e.indices where j > i && (e[i].0 - e[j].0) * (e[i].1 - e[j].1) < 0 { n += 1 } }
            }
            return n
        }
        var best = (rows, place, crossings())
        for round in 0..<24 {
            for c in round % 2 == 0 ? Array(rows.indices) : rows.indices.reversed() {
                let side = Set((round % 2 == 0 ? (c > 0 ? rows[c - 1] : []) : (c < last ? rows[c + 1] : [])))
                var want: [String: Double] = [:]
                for id in rows[c] {
                    let all = near[id] ?? [], use = round >= 16 ? all : all.filter(side.contains)
                    let y = use.compactMap { place[$0] }
                    want[id] = y.isEmpty ? place[id] ?? 0 : y.reduce(0, +) / Double(y.count)
                }
                let old = Dictionary(uniqueKeysWithValues: rows[c].enumerated().map { ($1, $0) })
                rows[c].sort { (want[$0]!, old[$0]!) < (want[$1]!, old[$1]!) }
                stack(c, want)
            }
            let n = crossings()
            if n <= best.2 { best = (rows, place, n) }
        }
        (rows, place, _) = best
        let top = place.map { $0.value - size($0.key) / 2 }.min()!, bottom = place.map { $0.value + size($0.key) / 2 }.max()!
        func at(_ c: Int) -> Double { Self.margin + Self.box.width / 2 + Double(c) * (Self.box.width + Self.gap.x) }
        func y(_ id: String) -> Double { place[id]! - top + y0 }
        boxes += nodes.map { Box(id: $0.id, x: at(column[$0.id]!), y: y($0.id)) }

        // Arrows that share a side of a box spread out along it
        var leaving: [String: [(String, Double)]] = [:], arriving = leaving
        for c in chains { leaving[c.stops[0], default: []].append((c.id, place[c.stops[1]]!)); arriving[c.stops.last!, default: []].append((c.id, place[c.stops[c.stops.count - 2]]!)) }
        func port(_ all: [(String, Double)], _ id: String) -> Double {
            let s = all.sorted { ($0.1, $0.0) < ($1.1, $1.0) }, i = s.firstIndex { $0.0 == id }!, step = min(13, (Self.box.height - 24) / Double(max(s.count - 1, 1)))
            return (Double(i) - Double(s.count - 1) / 2) * step
        }
        lines += chains.map { c in
            let a = c.stops[0], b = c.stops.last!, half = Self.box.width / 2
            var p = [Point(x: at(column[a]!) + half, y: y(a) + port(leaving[a]!, c.id))]
            for (i, s) in c.stops.enumerated() where i > 0 && i < c.stops.count - 1 {
                let x = at(column[a]! + i); p += [Point(x: x - half, y: y(s)), Point(x: x + half, y: y(s))]
            }
            return Line(id: c.id, points: p + [Point(x: at(column[b]!) - half, y: y(b) + port(arriving[b]!, c.id))])
        }
        return bottom - top
    }
    /// The curve from one point to the next: its two control points.
    public static func curve(_ a: Point, _ b: Point) -> (Point, Point) {
        let d = max(abs(b.x - a.x) * 0.5, 24)
        return (Point(x: a.x + d, y: a.y), Point(x: b.x - d, y: b.y))
    }
}
