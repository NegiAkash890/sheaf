import SwiftUI
import SheafCore

/// Lays collections out as books on a table, joined by strings where they have things in common.
/// Only the largest dozen lie open to view and only the strongest strings are drawn; every other collection
/// stands on a shelf below. A library of sixty collections stays as readable as one of six.
enum BookMap {
    struct Placed { let id: Int64; let at: CGPoint; let width: CGFloat }
    struct Tie { let a: Int64; let b: Int64; let strength: Double }
    struct Spine { let id: Int64; let rect: CGRect }
    struct Plan { var books: [Placed] = []; var ties: [Tie] = []; var shelf: [Spine] = []; var shelfY: CGFloat? = nil }

    static let limit = 12
    static let shelfHeight: CGFloat = 104

    private final class Kept { var key = ""; var plan = Plan() }
    private static let kept = [Kept(), Kept(), Kept(), Kept()]
    private static var turn = 0
    /// The last few layouts are kept: hovering redraws the picture many times a second and must not lay it out again.
    private static func remembered(_ key: String, _ make: () -> Plan) -> Plan {
        if let k = kept.first(where: { $0.key == key }) { return k.plan }
        let k = kept[turn % kept.count]; turn += 1
        k.key = key; k.plan = make()
        return k.plan
    }

    /// All collections. `ids` are largest first. `loose` is the id standing for files in no collection.
    static func overview(ids all: [Int64], sizes: [Int64: Int], links: [GraphInsights.GroupLink], loose: Int64, in size: CGSize, maxWidth: CGFloat = 116) -> Plan {
        let key = "o\(Int(size.width))x\(Int(size.height))|\(maxWidth)|\(all.map { "\($0):\(sizes[$0] ?? 0)" }.joined(separator: ","))|\(links.count)|\(links.first?.strength ?? 0)"
        return remembered(key) {
            let hasLoose = all.contains(loose)
            let books = all.filter { $0 != loose }
            let shown = Array(books.prefix(hasLoose ? limit - 1 : limit)) + (hasLoose ? [loose] : [])
            let rest = Array(books.dropFirst(hasLoose ? limit - 1 : limit))
            var plan = Plan()
            let floor = rest.isEmpty ? 0 : shelfHeight
            let area = CGRect(x: 0, y: 0, width: size.width, height: max(120, size.height - floor))
            let (slots, w) = grid(shown.count, in: area, maxWidth: maxWidth)
            let ties = strongest(links, among: Set(shown.filter { $0 != loose }))
            let order = settle(shown, slots: slots, ties: ties, width: w)
            plan.books = order.enumerated().map { Placed(id: $1, at: slots[$0], width: w) }
            plan.ties = ties
            if !rest.isEmpty { stand(rest, sizes: sizes, in: size, plan: &plan) }
            return plan
        }
    }

    /// One collection in the middle, its closest six on either side, the rest on the shelf.
    static func around(_ centre: Int64, ids all: [Int64], sizes: [Int64: Int], links: [GraphInsights.GroupLink], loose: Int64, in size: CGSize) -> Plan {
        let key = "a\(centre)|\(Int(size.width))x\(Int(size.height))|\(all.map { "\($0):\(sizes[$0] ?? 0)" }.joined(separator: ","))|\(links.count)"
        return remembered(key) {
            let near = links.filter { $0.a == centre || $0.b == centre }.sorted { $0.strength > $1.strength }.prefix(6)
            let others = near.map { $0.a == centre ? $0.b : $0.a }
            let rest = all.filter { $0 != centre && $0 != loose && !others.contains($0) }
            var plan = Plan()
            let h = max(180, size.height - (rest.isEmpty ? 0 : shelfHeight))
            let perSide = CGFloat(max(1, (others.count + 1) / 2))
            let small = max(46, min(96, size.width * 0.15, (h - 20) / perSide / 1.48))
            let big = max(80, min(168, size.width * 0.24, h / 1.7))
            plan.books.append(Placed(id: centre, at: CGPoint(x: size.width / 2, y: h / 2), width: big))
            // Strongest first, left then right, each side spread evenly from top to bottom.
            let left = others.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), right = others.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
            for (side, list) in [(CGFloat(0.13), left), (CGFloat(0.87), right)] {
                for (i, id) in list.enumerated() {
                    let y = h * (CGFloat(i) + 0.5) / CGFloat(list.count)
                    plan.books.append(Placed(id: id, at: CGPoint(x: max(small * 0.7, min(size.width - small * 0.7, size.width * side)), y: y), width: small))
                }
            }
            plan.ties = near.map { Tie(a: centre, b: $0.a == centre ? $0.b : $0.a, strength: $0.strength) }
            if !rest.isEmpty { stand(rest, sizes: sizes, in: size, plan: &plan) }
            return plan
        }
    }

    /// Each collection keeps its two strongest strings, and no more are drawn than can be followed by eye.
    static func strongest(_ links: [GraphInsights.GroupLink], among ids: Set<Int64>) -> [Tie] {
        var used: [Int64: Int] = [:], out: [Tie] = []
        for l in links.sorted(by: { $0.strength > $1.strength }) where ids.contains(l.a) && ids.contains(l.b) {
            guard used[l.a, default: 0] < 2 || used[l.b, default: 0] < 2, out.count < ids.count + 3 else { continue }
            used[l.a, default: 0] += 1; used[l.b, default: 0] += 1
            out.append(Tie(a: l.a, b: l.b, strength: l.strength))
        }
        return out
    }

    /// The columns that give the largest books, with every other column set a little lower so strings are not all level.
    static func grid(_ n: Int, in area: CGRect, maxWidth: CGFloat) -> ([CGPoint], CGFloat) {
        guard n > 0 else { return ([], maxWidth) }
        var best = (cols: 1, w: CGFloat(0))
        for cols in 1...max(1, min(n, 7)) {
            let rows = Int((Double(n) / Double(cols)).rounded(.up))
            let cw = area.width / CGFloat(cols), ch = area.height / CGFloat(rows)
            let w = min(maxWidth, cw / 1.42, ch / 1.3 / 1.22)
            if w > best.w + 0.5 { best = (cols, w) }
        }
        let cols = best.cols, rows = Int((Double(n) / Double(cols)).rounded(.up))
        let cw = area.width / CGFloat(cols), ch = area.height / CGFloat(rows)
        let drop = max(0, min(ch - best.w * 1.3 - 6, best.w * 0.22)) / 2
        var slots: [CGPoint] = []
        for i in 0..<n {
            let row = i / cols, inRow = min(cols, n - row * cols), col = i % cols
            let x = area.minX + (area.width - cw * CGFloat(inRow)) / 2 + cw * (CGFloat(col) + 0.5)
            let y = area.minY + ch * (CGFloat(row) + 0.5) + ((col + row) % 2 == 0 ? -drop : drop)
            slots.append(CGPoint(x: x, y: y))
        }
        return (slots, best.w)
    }

    /// Swaps books between places until the strings are as short as they get and none runs behind a third book.
    static func settle(_ ids: [Int64], slots: [CGPoint], ties: [Tie], width: CGFloat) -> [Int64] {
        guard ids.count > 2, !ties.isEmpty else { return ids }
        var place = ids
        let top = max(ties.map(\.strength).max() ?? 1, 1e-9)
        func cost(_ order: [Int64]) -> Double {
            var where_: [Int64: Int] = [:]
            for (i, id) in order.enumerated() { where_[id] = i }
            var sum = 0.0
            for t in ties {
                guard let i = where_[t.a], let j = where_[t.b] else { continue }
                let a = slots[i], b = slots[j]
                sum += Double(hypot(a.x - b.x, a.y - b.y)) * (0.5 + 0.5 * t.strength / top)
                for k in slots.indices where k != i && k != j && gap(slots[k], a, b) < width * 0.62 { sum += Double(width) * 2.5 }
            }
            return sum
        }
        var now = cost(place)
        for _ in 0..<12 {
            var improved = false
            for i in 0..<place.count {
                for j in (i + 1)..<max(i + 1, place.count) {
                    place.swapAt(i, j)
                    let c = cost(place)
                    if c < now - 0.01 { now = c; improved = true } else { place.swapAt(i, j) }
                }
            }
            if !improved { break }
        }
        return place
    }

    static func gap(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let u = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + u * dx), p.y - (a.y + u * dy))
    }

    /// The other collections side by side on a shelf, taller where they hold more files.
    static func stand(_ ids: [Int64], sizes: [Int64: Int], in size: CGSize, plan: inout Plan) {
        let pad: CGFloat = 24, base = size.height - 34
        let w = min(17, (size.width - 2 * pad) / CGFloat(ids.count))
        let most = Double(max(1, ids.map { sizes[$0] ?? 1 }.max() ?? 1))
        for (i, id) in ids.enumerated() {
            let h = 30 + 22 * CGFloat((Double(sizes[id] ?? 1) / most).squareRoot()) + CGFloat((id % 3 + 3) % 3)
            plan.shelf.append(Spine(id: id, rect: CGRect(x: pad + CGFloat(i) * w, y: base - h, width: max(2, w - 1), height: h)))
        }
        plan.shelfY = base
    }
}

/// The curve a string hangs in between two books.
func stringPath(_ a: CGPoint, _ b: CGPoint) -> Path {
    var p = Path()
    p.move(to: a)
    let sag = min(12, hypot(a.x - b.x, a.y - b.y) * 0.05)
    p.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + sag))
    return p
}

extension GraphicsContext {
    func clothShading(_ index: Int, origin: CGPoint) -> Shading {
        if let img = Look.image("cloth-\(((index % 12) + 12) % 12)", points: 150) { return .tiledImage(Image(nsImage: img), origin: origin) }
        return .color(Look.cloth(index))
    }

    /// A book lying on the table, drawn the way `Book` looks.
    mutating func book(at c: CGPoint, width w: CGFloat, cloth: Int, label: String, count: Int, logo: BookStamp? = nil, ring: Color? = nil) {
        let h = w * 1.3
        let cover = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
        let edge = min(0.12, 0.035 + 0.014 * CGFloat(log2(Double(max(count, 1))))) * w
        fill(Path(CGRect(x: cover.maxX - 4, y: cover.minY + 3, width: edge + 4, height: h - 5)), with: .color(Color(red: 0.90, green: 0.88, blue: 0.82)))
        stroke(Path { p in p.move(to: CGPoint(x: cover.maxX + edge / 2, y: cover.minY + 4)); p.addLine(to: CGPoint(x: cover.maxX + edge / 2, y: cover.maxY - 3)) },
               with: .color(Color(red: 0.75, green: 0.72, blue: 0.64)), lineWidth: 0.6)
        let shape = Path(roundedRect: cover, cornerRadius: max(1.5, w * 0.03))
        fill(shape, with: clothShading(cloth, origin: cover.origin))
        fill(Path(CGRect(x: cover.minX, y: cover.minY, width: w * 0.075, height: h)), with: .color(.black.opacity(0.10)))
        fill(Path(CGRect(x: cover.minX + w * 0.075, y: cover.minY, width: 1, height: h)), with: .color(.black.opacity(0.28)))
        if let ring { stroke(Path(roundedRect: cover.insetBy(dx: -3, dy: -3), cornerRadius: 4), with: .color(ring), lineWidth: 2.5) }
        guard w >= 40 else {
            fill(Path(CGRect(x: cover.minX + w * 0.28, y: cover.minY + h * 0.16, width: w * 0.5, height: h * 0.26)), with: .color(Theme.cream))
            return
        }
        // The label: the name at the largest size that fits its box, then the number of files.
        let box = CGRect(x: cover.minX + w * 0.18, y: cover.minY + h * 0.11, width: w * 0.72, height: h * 0.62)
        let inner = box.width - w * 0.11
        var chosen: (GraphicsContext.ResolvedText, CGSize)?
        for s in [min(18, w * 0.105), w * 0.092, w * 0.08] {
            let size = max(8, s)
            let t = resolve(Text(label.isEmpty ? "Naming" : label).font(.system(size: size, weight: .semibold)).foregroundStyle(Theme.deep))
            let longest = (label.components(separatedBy: " ").max { $0.count < $1.count } ?? label)
            let word = resolve(Text(longest).font(.system(size: size, weight: .semibold))).measure(in: CGSize(width: 1000, height: 100))
            let m = t.measure(in: CGSize(width: inner, height: size * 1.3 * 3))
            chosen = (t, m)
            if word.width <= inner, m.height <= box.height * 0.7 { break }
        }
        guard let (title, ts) = chosen else { return }
        let small = max(8, min(13, w * 0.082))
        let countText = resolve(Text(w > 74 ? "\(count) \(count == 1 ? "file" : "files")" : "\(count)").font(.system(size: small)).foregroundStyle(Theme.labelNote))
        let cs = countText.measure(in: CGSize(width: inner, height: 40))
        let pad = w * 0.055
        fill(Path(CGRect(x: box.minX, y: box.minY, width: box.width, height: ts.height + cs.height + 2 * pad + 2)), with: .color(Theme.cream))
        draw(title, in: CGRect(x: box.minX + pad, y: box.minY + pad, width: inner, height: ts.height + 1))
        draw(countText, at: CGPoint(x: box.minX + pad, y: box.minY + pad + ts.height + 2), anchor: .topLeading)
        // The logo, in the cloth left under the label, when there is room for it.
        let top = box.minY + ts.height + cs.height + 2 * pad + 2, room = cover.maxY - top, side = min(w * 0.3, room * 0.66)
        if let logo, side >= 14 {
            drawIcon(logo.icon, in: CGRect(x: box.midX - side / 2, y: top + (room - side) / 2, width: side, height: side), color: Look.stamping(cloth))
        }
    }

    /// Two loose sheets, for files in no collection.
    mutating func looseSheets(at c: CGPoint, width w: CGFloat, count: Int, ring: Color? = nil) {
        let h = w * 1.22
        for (i, tilt) in [3.5, -1.5].enumerated() {
            var layer = self
            layer.translateBy(x: c.x + CGFloat(i) * -2, y: c.y + CGFloat(i) * 2)
            layer.rotate(by: .degrees(tilt))
            let r = CGRect(x: -w * 0.46, y: -h / 2, width: w * 0.92, height: h)
            layer.fill(Path(r), with: .color(.white))
            layer.stroke(Path(r), with: .color(Theme.deep.opacity(0.3)), lineWidth: 0.8)
        }
        if let ring { stroke(Path(CGRect(x: c.x - w / 2 - 3, y: c.y - h / 2 - 3, width: w + 6, height: h + 6)), with: .color(ring), lineWidth: 2.5) }
        guard w >= 40 else { return }
        let size = max(8, min(15, w * 0.095))
        let t = resolve(Text("Not in a collection").font(.system(size: size, weight: .semibold)).foregroundStyle(Theme.deep))
        let m = t.measure(in: CGSize(width: w * 0.7, height: size * 4))
        draw(t, in: CGRect(x: c.x - w * 0.36, y: c.y - h * 0.36, width: w * 0.72, height: m.height + 1))
        draw(Text("\(count)").font(.system(size: max(8, size - 1))).foregroundStyle(Theme.labelNote), at: CGPoint(x: c.x - w * 0.36, y: c.y - h * 0.36 + m.height + 3), anchor: .topLeading)
    }

    /// The shelf and the books standing on it.
    mutating func shelf(_ plan: BookMap.Plan, width: CGFloat, cloth: (Int64) -> Int, lit: Int64?) {
        guard let y = plan.shelfY else { return }
        for s in plan.shelf {
            let r = lit == s.id ? s.rect.offsetBy(dx: 0, dy: -5) : s.rect
            fill(Path(roundedRect: r, cornerRadius: 1), with: clothShading(cloth(s.id), origin: r.origin))
            if r.width > 7 { fill(Path(CGRect(x: r.minX + 1.5, y: r.minY + 6, width: r.width - 3, height: 7)), with: .color(Theme.cream.opacity(0.9))) }
        }
        fill(Path(CGRect(x: 24, y: y, width: width - 48, height: 3)), with: .color(Theme.leafGreen))
    }

    /// A file as a sheet, for the Graph.
    mutating func sheet(_ r: CGRect, ext: String, dimmed: Bool = false) {
        let w = r.height * 0.78, f = r.height * 0.22
        let b = CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height)
        var p = Path()
        p.move(to: b.origin); p.addLine(to: CGPoint(x: b.maxX - f, y: b.minY)); p.addLine(to: CGPoint(x: b.maxX, y: b.minY + f))
        p.addLine(to: CGPoint(x: b.maxX, y: b.maxY)); p.addLine(to: CGPoint(x: b.minX, y: b.maxY)); p.closeSubpath()
        fill(p, with: .color(.white.opacity(dimmed ? 0.7 : 1)))
        stroke(p, with: .color(Color(red: 0.44, green: 0.56, blue: 0.50)), lineWidth: 0.8)
        if r.height >= 22 {
            draw(Text(String(ext.uppercased().prefix(4))).font(.system(size: max(6.5, r.height * 0.24), weight: .semibold)).foregroundStyle(Theme.deep),
                 at: CGPoint(x: b.midX, y: b.maxY - r.height * 0.22))
        }
    }
}
