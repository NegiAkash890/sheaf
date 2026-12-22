import SwiftUI

/// Loose stalks lying about, drawn together into a sheaf as the work goes on, and tied at the end.
/// How far they have gathered is how far the work has got; the loose ones drift a little so it never looks stuck.
struct GatheringSheaf: View {
    /// 0 is all scattered, 1 is tied. Nil leaves everything where it is.
    let target: Double?
    /// Small sizes use fewer, bolder stalks.
    var small = false
    @State private var motion = Motionless()

    /// Where the drawing has got to. It eases towards the target, so a jump in the numbers never looks like one.
    private final class Motionless {
        var shown = 0.0, goal = 0.0, last: Date?
        func step(to target: Double?, at now: Date) -> Double {
            if let target { goal = min(1, max(0, target)) }
            defer { last = now }
            if Motion.reduced { shown = goal; return shown }
            let dt = min(0.25, max(0, last.map { now.timeIntervalSince($0) } ?? 0))
            shown += (goal - shown) * (1 - exp(-dt * 1.6))
            if goal == 1, shown > 0.996 { shown = 1 }
            return shown
        }
    }

    struct Stalk {
        let angle, ear, tail, x, y, turn, phase, side: Double
        let color: Color
    }
    private static func noise(_ i: Int, _ s: Int) -> Double { let v = sin(Double(i) * 127.1 + Double(s) * 311.7) * 43758.5453; return v - v.rounded(.down) }
    private static let colors: [Color] = [
        Color(red: 0.561, green: 0.710, blue: 0.624), Color(red: 0.749, green: 0.839, blue: 0.776), Color(red: 0.369, green: 0.596, blue: 0.502),
        Color(red: 0.894, green: 0.835, blue: 0.655), Color(red: 0.867, green: 0.918, blue: 0.878), Color(red: 0.804, green: 0.722, blue: 0.478)]
    private static func make(_ n: Int, step: Int) -> [Stalk] {
        (0..<n).map { i in
            let k = Double((i * step) % n) / Double(n - 1) - 0.5, a = k * 1.28 + (noise(i, 1) - 0.5) * 0.05
            return Stalk(angle: a, ear: 84 + noise(i, 2) * 24 - abs(a) * 18, tail: 50 + noise(i, 3) * 8, x: 18 + noise(i, 5) * 114,
                         y: 20 + (Double(i) + 0.5) / Double(n) * 196, turn: (noise(i, 7) - 0.5) * 5.6, phase: noise(i, 8) * 6.28, side: k * 13,
                         color: colors[Int(noise(i, 4) * Double(colors.count)) % colors.count])
        }
    }
    private static let many = make(26, step: 7), few = make(11, step: 3)

    var body: some View {
        TimelineView(.animation(minimumInterval: small ? 1.0 / 12 : 1.0 / 24, paused: Motion.reduced)) { tl in
            Canvas { ctx, size in
                let p = motion.step(to: target, at: tl.date)
                // Drawn on a sheet 150 by 236, centred in whatever room there is.
                let s = size.height / 236
                ctx.translateBy(x: size.width / 2, y: 0)
                ctx.scaleBy(x: s, y: s)
                ctx.translateBy(x: -75, y: 0)
                draw(ctx, p, tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000))
            }
        }
        .background(Theme.deep)
        .clipped()
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: GraphicsContext, _ p: Double, _ t: Double) {
        let stalks = small ? Self.few : Self.many, n = Double(stalks.count)
        let cx = 75.0, cy = 150.0
        let near = stalks.indices.map { i -> Double in
            let u = min(1, max(0, (p * (n + 4) - Double(i)) / 5))
            return u * u * (3 - 2 * u)
        }
        // The ones still lying about are underneath; in the sheaf the outer ones are.
        let order = stalks.indices.sorted { near[$0] != near[$1] ? near[$0] < near[$1] : abs(stalks[$0].angle) > abs(stalks[$1].angle) }
        for i in order {
            let s = stalks[i], v = near[i], q = 1 - v
            var c = ctx
            c.opacity = 0.5 + 0.5 * v
            c.translateBy(x: s.x + (cx + s.side - s.x) * v + q * 3 * sin(t * 0.8 + s.phase),
                          y: s.y + (cy - s.y) * v + q * 3 * cos(t * 0.6 + s.phase) - sin(v * .pi) * 10)
            c.rotate(by: .radians(s.turn * q + s.angle * v + q * 0.06 * sin(t * 0.7 + s.phase)))
            c.scaleBy(x: 0.56 + 0.44 * v, y: 0.56 + 0.44 * v)
            stalk(c, s)
        }
        let turns = Int((max(0, (p - 0.8) / 0.2) * 6).rounded())
        for j in 0..<turns {
            let y = cy + 1 + Double(j) * 2.2, w = 8.6 + abs(Double(j) - 2.5) * 0.3
            var path = Path()
            path.move(to: CGPoint(x: cx - w, y: y)); path.addQuadCurve(to: CGPoint(x: cx + w, y: y), control: CGPoint(x: cx, y: y + 2.4))
            ctx.stroke(path, with: .color(Theme.twineEdge), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            ctx.stroke(path, with: .color(Color(red: 0.89, green: 0.84, blue: 0.682)), style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
        }
        if p >= 0.995 {
            for d in [-1.0, 1.0] {
                var end = Path()
                end.move(to: CGPoint(x: cx + d * 2, y: cy + 10)); end.addQuadCurve(to: CGPoint(x: cx + d * 21, y: cy + 40), control: CGPoint(x: cx + d * 20, y: cy + 15))
                ctx.stroke(end, with: .color(Theme.twine), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
        }
    }

    /// One stalk. 0,0 is where the string goes round it; the ear is above, the cut end below.
    private func stalk(_ ctx: GraphicsContext, _ s: Stalk) {
        let paint = GraphicsContext.Shading.color(s.color)
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: s.tail)); stem.addLine(to: CGPoint(x: 0, y: -s.ear + 30))
        ctx.stroke(stem, with: paint, style: StrokeStyle(lineWidth: small ? 2.6 : 1.1, lineCap: .round))
        var grains = Path()
        for j in 0..<6 {
            let y = -s.ear + 31 - Double(j) * 5, w = (small ? 2.3 : 1.55) - Double(j) * 0.09
            for d in [-1.0, 1.0] {
                let place = CGAffineTransform(translationX: d * 0.7, y: y).rotated(by: d * 0.5)
                grains.addPath(Path(ellipseIn: CGRect(x: -w, y: -7.3, width: 2 * w, height: 7.8)), transform: place)
            }
        }
        grains.addPath(Path(ellipseIn: CGRect(x: -1.25, y: -s.ear - 5.4, width: 2.5, height: 7.8)))
        ctx.fill(grains, with: paint)
        guard !small else { return }
        var beard = Path()
        for j in -3...3 {
            beard.move(to: CGPoint(x: Double(j) * 0.6, y: -s.ear + 4)); beard.addLine(to: CGPoint(x: Double(j) * 2.6, y: -s.ear - 15 + abs(Double(j)) * 2))
        }
        ctx.stroke(beard, with: .color(s.color.opacity(0.75)), lineWidth: 0.45)
    }
}

/// The small round one, for short waits: a green arc on a sage ring, in place of the Mac's own spinner.
struct SheafRingStyle: ProgressViewStyle {
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let d: CGFloat = size == .small || size == .mini ? 15 : 26
        VStack(spacing: Gap.small) {
            ZStack {
                Circle().stroke(Theme.sage, lineWidth: d * 0.16)
                if let f = configuration.fractionCompleted {
                    Circle().trim(from: 0, to: max(0.03, min(1, f))).stroke(Theme.accent, style: StrokeStyle(lineWidth: d * 0.16, lineCap: .round)).rotationEffect(.degrees(-90))
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                        Circle().trim(from: 0, to: 0.3).stroke(Theme.accent, style: StrokeStyle(lineWidth: d * 0.16, lineCap: .round))
                            .rotationEffect(.degrees(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
                    }
                }
            }
            .padding(d * 0.08).frame(width: d, height: d)
            configuration.label.font(.line).foregroundStyle(.secondary)
        }
    }
}
extension ProgressViewStyle where Self == SheafRingStyle { static var sheafRing: SheafRingStyle { SheafRingStyle() } }
