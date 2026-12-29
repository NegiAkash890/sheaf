import SwiftUI
import AppKit
import SheafCore

// The Sheaf look. One object stands for each thing, on every screen:
//   Book           a collection
//   Page           a file
//   Seal           a person; with a pin for a place, a box for an organisation or thing
//   Twine          two things in common (thicker means more)
//   CalendarLeaf   a date
//   Slip           a question for you (yellow is used for nothing else but found words)
//   LooseSheets    files that are in no collection
// The cloth, paper and wheat pictures are drawn for Sheaf and live in Resources/Look.

/// The pictures in Resources/Look. Missing ones fall back to plain colours, so a screen never comes up empty.
enum Look {
    static let folder: URL? = {
        let fm = FileManager.default
        var places: [URL] = []
        if let d = ProcessInfo.processInfo.environment["SHEAF_LOOK_DIR"] { places.append(URL(fileURLWithPath: d, isDirectory: true)) }
        if let r = Bundle.main.resourceURL { places.append(r.appendingPathComponent("Look", isDirectory: true)) }
        // Run from a build folder: the repository's own copy is a few folders up.
        var up = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        for _ in 0..<7 { up.deleteLastPathComponent(); places.append(up.appendingPathComponent("Resources/Look", isDirectory: true)) }
        return places.first { fm.fileExists(atPath: $0.appendingPathComponent("cloth-0.jpg").path) }
    }()
    private static let cache = NSCache<NSString, NSImage>()

    /// `points` is the width it is drawn at when tiled; nil keeps the picture's own size.
    static func image(_ name: String, points: CGFloat? = nil) -> NSImage? {
        let key = "\(name)|\(points ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let f = folder, let img = NSImage(contentsOf: f.appendingPathComponent(name + ".jpg")) else { return nil }
        if let p = points, img.size.width > 0 { img.size = NSSize(width: p, height: p * img.size.height / img.size.width) }
        cache.setObject(img, forKey: key)
        return img
    }

    /// The cover cloths, in the order collections take them: sage, green, wheat, ink, linen, moss, then quieter relatives.
    static let cloths: [(Double, Double, Double)] = [
        (0.561, 0.710, 0.624), (0.169, 0.439, 0.349), (0.812, 0.710, 0.424), (0.090, 0.286, 0.231),
        (0.851, 0.812, 0.706), (0.373, 0.451, 0.314), (0.310, 0.561, 0.525), (0.718, 0.788, 0.659),
        (0.541, 0.498, 0.337), (0.239, 0.373, 0.420), (0.663, 0.722, 0.682), (0.486, 0.604, 0.353)]
    static func cloth(_ i: Int) -> Color {
        let c = cloths[((i % cloths.count) + cloths.count) % cloths.count]
        return Color(red: c.0, green: c.1, blue: c.2)
    }
    /// Whether light lettering reads better on this cloth than dark.
    static func isDark(_ i: Int) -> Bool {
        let c = cloths[((i % cloths.count) + cloths.count) % cloths.count]
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2) < 0.25
    }
    /// A stamped logo: pale gold on dark cloth, ink on light cloth.
    static func stamping(_ i: Int) -> Color { isDark(i) ? Color(red: 0.918, green: 0.863, blue: 0.698).opacity(0.9) : Theme.deep.opacity(0.62) }
    /// Lettering straight on the cloth.
    static func lettering(_ i: Int) -> Color { isDark(i) ? .white : Theme.deep }
}

/// The five distances and text sizes every screen is built from.
enum Gap {
    static let hair: CGFloat = 4, small: CGFloat = 8, item: CGFloat = 12, inside: CGFloat = 16, panel: CGFloat = 24, page: CGFloat = 32, section: CGFloat = 48
}
extension Font {
    static let pageTitle = Font.system(size: 38, weight: .semibold)
    static let bigTitle = Font.system(size: 28, weight: .semibold)
    static let blockTitle = Font.system(size: 20, weight: .semibold)
    static let line = Font.system(size: 14)
    static let lineStrong = Font.system(size: 14, weight: .semibold)
    static let note = Font.system(size: 12)
    static let noteStrong = Font.system(size: 12, weight: .semibold)
}

/// Woven book cloth, filling whatever it is given.
struct ClothFill: View {
    let index: Int
    var body: some View {
        if let img = Look.image("cloth-\(((index % 12) + 12) % 12)", points: 150) {
            Image(nsImage: img).resizable(resizingMode: .tile)
        } else {
            Look.cloth(index)
        }
    }
}

/// A picture that fills its frame, cropped.
struct LookPicture: View {
    let name: String
    var alignment: Alignment = .center
    var body: some View {
        Color.clear.overlay(alignment: alignment) {
            if let img = Look.image(name) { Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

// MARK: Collections

/// A collection as a cloth-bound book. More files make a thicker book. Given a `logo`, it is
/// stamped into the cover, as on old clothbound books; only the big books in Collections carry one.
struct Book: View {
    let label: String
    let count: Int
    let cloth: Int
    var logo: BookStamp? = nil
    var width: CGFloat = 124
    var lifted = false

    static func height(_ width: CGFloat) -> CGFloat { (width * 1.3).rounded() }
    private var depth: CGFloat { min(0.12, 0.035 + 0.014 * CGFloat(log2(Double(max(count, 1))))) * width }
    /// All a book takes, cover and page edges, so a row of them lines up whatever their thickness.
    static func outer(_ width: CGFloat) -> CGFloat { width * 1.12 }

    var body: some View {
        let h = Self.height(width)
        ZStack(alignment: .topLeading) {
            PageEdges().frame(width: depth + 8, height: h - 6).offset(x: width - 8, y: 4)
            ClothFill(index: cloth)
                .frame(width: width, height: h)
                .overlay(alignment: .leading) {
                    // The hinge: a pressed line beside the spine.
                    HStack(spacing: 0) {
                        Color.black.opacity(0.10).frame(width: width * 0.075)
                        Color.black.opacity(0.28).frame(width: 1)
                        Color.white.opacity(0.16).frame(width: 1)
                    }
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 5, topTrailingRadius: 5))
            VStack(spacing: 0) {
                BookLabel(label: label, count: count, width: width)
                // The stamp sits in the middle of the cloth left under the label, however long the name is.
                stamp.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: width * 0.7, height: h - width * 0.18)
            .offset(x: width * 0.19, y: width * 0.14)
        }
        .frame(width: Self.outer(width), height: h, alignment: .topLeading)
        .offset(y: lifted ? -6 : 0)
        .animation(Motion.quick, value: lifted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label.isEmpty ? "Unnamed collection" : label), \(count) \(count == 1 ? "file" : "files")")
    }

    /// Pale gold on dark cloth, ink on light cloth.
    @ViewBuilder private var stamp: some View {
        if let logo { SheafIcons.sized(logo.icon, (width * 0.38).rounded()).foregroundStyle(Look.stamping(cloth)).allowsHitTesting(false) } else { Color.clear }
    }
}

private struct BookLabel: View {
    let label: String
    let count: Int
    let width: CGFloat
    var body: some View {
        // Small enough that the longest word fits on one line: a name never breaks in the middle of a word.
        let longest = CGFloat(label.split(separator: " ").map(\.count).max() ?? 6)
        let size = max(7.5, min(17, max(9.5, width * 0.1), width * 0.59 / (longest * 0.6)))
        VStack(alignment: .leading, spacing: 3) {
            Text(label.isEmpty ? "Naming" : label)
                .font(.system(size: size, weight: .semibold)).foregroundStyle(Theme.deep)
                .lineLimit(3).minimumScaleFactor(0.82).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(count) \(count == 1 ? "file" : "files")").font(.system(size: max(9, size - 1.5))).foregroundStyle(Theme.labelNote).monospacedDigit()
        }
        .padding(.horizontal, width * 0.055).padding(.vertical, width * 0.055)
        .frame(width: width * 0.7, alignment: .leading)
        .background(Theme.cream)
    }
}

/// The cut edge of a book's pages.
private struct PageEdges: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.925, green: 0.906, blue: 0.851)))
            var x: CGFloat = 2
            while x < size.width {
                ctx.fill(Path(CGRect(x: x, y: 0, width: 0.6, height: size.height)), with: .color(Color(red: 0.75, green: 0.72, blue: 0.64)))
                x += 2.2
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 2, topTrailingRadius: 2))
    }
}

/// A collection's book lying flat, seen from its spine, for places too narrow to stand books in.
/// The spine is long, so the whole name fits on its label. More files make a thicker book.
struct LyingBook: View {
    let label: String
    let count: Int
    let cloth: Int
    let width: CGFloat
    var pulled = false

    static func height(_ count: Int) -> CGFloat { (26 + min(8, CGFloat(log2(Double(max(count, 1)))) * 1.05)).rounded() }
    /// Books in a pile are never quite the same length or quite in line.
    static func room(_ i: Int, in full: CGFloat) -> (width: CGFloat, lead: CGFloat) {
        let k = [(1.0, 0.0), (0.93, 0.045), (0.975, 0.012), (0.90, 0.07), (0.945, 0.025), (0.92, 0.055), (0.97, 0.0)][i % 7]
        return ((full * CGFloat(k.0)).rounded(), (full * CGFloat(k.1)).rounded())
    }

    var body: some View {
        let h = Self.height(count)
        ClothFill(index: cloth)
            .overlay(alignment: .leading) { bands.padding(.leading, 11) }
            .overlay(alignment: .trailing) { bands.padding(.trailing, 11) }
            // The spine is rounded: a little light along the top, a little shade along the bottom.
            .overlay(alignment: .top) { Color.white.opacity(0.22).frame(height: 1) }
            .overlay(alignment: .bottom) { Color.black.opacity(0.20).frame(height: 2) }
            .overlay(alignment: .leading) {
                HStack(spacing: Gap.small) {
                    Text(label.isEmpty ? "Naming" : label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.deep).lineLimit(1).truncationMode(.tail)
                    Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.labelNote).monospacedDigit().fixedSize()
                }
                .padding(.horizontal, 9).frame(height: h - 8).background(Theme.cream)
                .padding(.leading, 26).padding(.trailing, 22)
            }
            .frame(width: width, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .offset(x: pulled ? 6 : 0)
            .animation(Motion.quick, value: pulled)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(count) \(count == 1 ? "file" : "files")")
    }

    private var bands: some View {
        HStack(spacing: 3) { Color.black.opacity(0.22).frame(width: 1); Color.black.opacity(0.22).frame(width: 1) }
    }
}

/// Collections in a pile, the largest at the bottom. Clicking one opens it.
struct BookPile: View {
    @EnvironmentObject var state: AppState
    let clusters: [Cluster]
    let width: CGFloat
    var open: ((Int64) -> Void)? = nil
    @State private var hover: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(clusters.enumerated()).reversed(), id: \.element.id) { i, c in
                let room = LyingBook.room(i, in: width)
                LyingBook(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), width: room.width, pulled: open != nil && hover == c.id)
                    .onTapGesture { open?(c.id) }
                    .onHover { hover = $0 ? c.id : (hover == c.id ? nil : hover) }
                    .accessibilityAddTraits(open == nil ? [] : .isButton)
                    .accessibilityAction { open?(c.id) }
                    .padding(.leading, room.lead)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(width: width, alignment: .leading)
        .animation(Motion.spring, value: clusters.count)
    }
}

/// The same book small enough to stand beside a name in a line of text.
struct SmallBook: View {
    let color: Color
    var size: CGFloat = 16
    init(color: Color, size: CGFloat = 16) { self.color = color; self.size = size }
    init(cloth: Int, size: CGFloat = 16) { self.init(color: Look.cloth(cloth), size: size) }
    var body: some View {
        let w = (size * 0.8).rounded()
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 1).fill(Color(red: 0.88, green: 0.86, blue: 0.80)).frame(width: w * 0.5, height: size - 2).offset(x: w * 0.5 + 1.5, y: 1)
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: w, height: size)
            Rectangle().fill(.black.opacity(0.18)).frame(width: 1, height: size).offset(x: w * 0.16)
            Rectangle().fill(Theme.cream).frame(width: w * 0.5, height: size * 0.3).offset(x: w * 0.3, y: size * 0.18)
        }
        .frame(width: w + 2, height: size, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// Files that are in no collection: two loose sheets.
struct LooseSheets: View {
    let count: Int
    var width: CGFloat = 124
    var body: some View {
        let h = Book.height(width)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white).overlay(Rectangle().stroke(Theme.deep.opacity(0.25), lineWidth: 0.7))
                .frame(width: width * 0.94, height: h * 0.94).rotationEffect(.degrees(2.4)).offset(x: 3, y: 2)
            Rectangle().fill(.white).overlay(Rectangle().stroke(Theme.deep.opacity(0.25), lineWidth: 0.7))
                .frame(width: width * 0.94, height: h * 0.94).rotationEffect(.degrees(-1.2)).offset(x: 1, y: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text("Not in a collection").font(.system(size: max(9.5, min(15, width * 0.094)), weight: .semibold)).foregroundStyle(Theme.deep)
                Text("\(count) \(count == 1 ? "file" : "files")").font(.system(size: max(9, min(13, width * 0.082)))).foregroundStyle(Theme.labelNote)
            }
            .frame(width: width * 0.68, alignment: .leading)
            .offset(x: width * 0.14, y: width * 0.18)
        }
        .frame(width: Book.outer(width), height: h, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// A collection's name with its book, as a link.
struct BookName: View {
    let label: String
    let cloth: Int
    var count: Int? = nil
    var onInk = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: Gap.small) {
                SmallBook(cloth: cloth, size: 18)
                Text(label.isEmpty ? "Naming" : label).font(.lineStrong).lineLimit(1).underline(hover)
                if let count { Text("\(count)").font(.line).monospacedDigit().opacity(0.7) }
            }
            .foregroundStyle(onInk ? Color.white : Theme.ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help("Open \(label)")
    }
}

// MARK: People, places, things

/// A person's initials pressed into a round seal. Places carry a pin, organisations and things a box.
struct Seal: View {
    let name: String
    let type: String
    var size: CGFloat = 28

    enum Kind { case person, place, thing }
    static func kind(_ type: String) -> Kind {
        switch nameIcon(type) {
        case "person.crop.circle": return .person
        case "mappin.circle": return .place
        default: return .thing
        }
    }
    static func initials(_ name: String) -> String {
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        guard let a = words.first?.first else { return "?" }
        guard words.count > 1, let b = words.last?.first else { return String(a).uppercased() }
        return (String(a) + String(b)).uppercased()
    }

    var body: some View {
        let kind = Self.kind(type)
        let wax = kind == .person ? Color(red: 0.812, green: 0.878, blue: 0.827) : Color(red: 0.894, green: 0.835, blue: 0.655)
        ZStack {
            Circle().fill(wax)
            Circle().strokeBorder(Theme.deep.opacity(0.18), lineWidth: 1)
            Circle().strokeBorder(Theme.deep.opacity(0.22), lineWidth: max(0.6, size * 0.02)).padding(size * 0.09)
            switch kind {
            case .person: Text(Self.initials(name)).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Theme.deep)
            case .place: SheafIcons.sized("mappin.circle", (size * 0.48).rounded()).foregroundStyle(Theme.deep)
            case .thing: SheafIcons.sized("shippingbox", (size * 0.48).rounded()).foregroundStyle(Theme.deep)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A name with its seal, as a link.
struct SealName: View {
    let name: String
    let type: String
    var count: Int? = nil
    var onInk = false
    var size: CGFloat = 26
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: Gap.small) {
                Seal(name: name, type: type, size: size)
                Text(name).font(.lineStrong).lineLimit(1).underline(hover)
                if let count { Text("\(count)").font(.line).monospacedDigit().opacity(0.7) }
            }
            .foregroundStyle(onInk ? Color.white : Theme.ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help("Every file that mentions \(name)")
    }
}

// MARK: Dates

/// A day torn from a calendar. Rust once the day has passed.
struct CalendarLeaf: View {
    let date: Date
    var width: CGFloat = 44
    var body: some View {
        let passed = Calendar.current.startOfDay(for: date) < Calendar.current.startOfDay(for: Date())
        let big = width > 80
        let h = width * 1.12
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white).overlay(Rectangle().stroke(Theme.deep.opacity(0.25), lineWidth: 0.7)).frame(width: width, height: h).offset(x: 2.5, y: 2.5)
            VStack(spacing: 0) {
                Text(date, format: .dateTime.month(big ? .wide : .abbreviated))
                    .font(.system(size: big ? width * 0.15 : width * 0.25, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: width, height: h * 0.29).background(passed ? Theme.rust : Theme.leafGreen)
                Text(date, format: .dateTime.day()).font(.system(size: width * 0.42, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(passed ? Theme.rust : Theme.deep)
                    .frame(width: width, height: h * 0.71).background(Color.white)
            }
            .overlay(alignment: .bottomTrailing) {
                FoldedCorner().frame(width: width * 0.18, height: width * 0.18)
            }
            .overlay(Rectangle().stroke(Theme.deep.opacity(0.25), lineWidth: 0.7))
        }
        .frame(width: width + 3, height: h + 3, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(date: .long, time: .omitted))
    }
}

/// The turned-up lower corner of a sheet.
private struct FoldedCorner: View {
    var body: some View {
        Canvas { ctx, s in
            var gone = Path(); gone.move(to: CGPoint(x: s.width, y: 0)); gone.addLine(to: CGPoint(x: s.width, y: s.height)); gone.addLine(to: CGPoint(x: 0, y: s.height)); gone.closeSubpath()
            ctx.fill(gone, with: .color(Color(red: 0.93, green: 0.93, blue: 0.90)))
            var flap = Path(); flap.move(to: .zero); flap.addLine(to: CGPoint(x: s.width, y: 0)); flap.addLine(to: CGPoint(x: 0, y: s.height)); flap.closeSubpath()
            ctx.fill(flap, with: .color(Color(red: 0.78, green: 0.86, blue: 0.80)))
        }
    }
}

extension RadarItem {
    /// "in 82 days", "today", "17 days ago".
    var when: String {
        let d = daysLeft()
        if d == 0 { return "today" }
        return d > 0 ? "in \(d) \(d == 1 ? "day" : "days")" : "\(-d) \(d == -1 ? "day" : "days") ago"
    }
}

// MARK: Files

/// A file as a sheet with a folded corner and its kind at the bottom. Photos show themselves (see FileIcon).
struct PageIcon: View {
    let ext: String
    var size: CGFloat
    var body: some View {
        let w = (size * 0.78).rounded(), fold = size * 0.22
        Canvas { ctx, s in
            var p = Path()
            p.move(to: CGPoint(x: 0.5, y: 0.5)); p.addLine(to: CGPoint(x: s.width - fold, y: 0.5)); p.addLine(to: CGPoint(x: s.width - 0.5, y: fold))
            p.addLine(to: CGPoint(x: s.width - 0.5, y: s.height - 0.5)); p.addLine(to: CGPoint(x: 0.5, y: s.height - 0.5)); p.closeSubpath()
            ctx.fill(p, with: .color(.white))
            var f = Path(); f.move(to: CGPoint(x: s.width - fold, y: 0.5)); f.addLine(to: CGPoint(x: s.width - fold, y: fold)); f.addLine(to: CGPoint(x: s.width - 0.5, y: fold)); f.closeSubpath()
            ctx.fill(f, with: .color(Color(red: 0.78, green: 0.86, blue: 0.80)))
            ctx.stroke(p, with: .color(Color(red: 0.44, green: 0.56, blue: 0.50)), lineWidth: 0.8)
        }
        .overlay(alignment: .bottom) {
            if size >= 24 {
                Text(ext.isEmpty ? "FILE" : String(ext.uppercased().prefix(4)))
                    .font(.system(size: max(7, size * 0.26), weight: .semibold)).foregroundStyle(Theme.deep)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 1.5).padding(.bottom, size * 0.1)
            }
        }
        .frame(width: w, height: size)
        .frame(width: size, height: size)
    }
}

// MARK: Pages

/// The ink band every screen opens with: its name, a line about it, and its controls.
struct InkHeader<Below: View, Actions: View>: View {
    let title: String
    let detail: String
    var small = false
    let below: Below
    let actions: Actions

    init(_ title: String, detail: String = "", small: Bool = false, @ViewBuilder below: () -> Below, @ViewBuilder actions: () -> Actions) {
        self.title = title; self.detail = detail; self.small = small; self.below = below(); self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text(title).font(small ? .bigTitle : .pageTitle).tracking(small ? -0.3 : -0.8).foregroundStyle(.white)
                    .lineLimit(small ? 1 : 2).truncationMode(.middle).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty { Text(detail).font(.line).foregroundStyle(Theme.onInk).lineLimit(2) }
                below
            }
            .layoutPriority(1)
            Spacer(minLength: Gap.small)
            actions
        }
        .padding(.horizontal, Gap.page).padding(.top, Gap.small).padding(.bottom, small ? Gap.inside : Gap.panel)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.deep, ignoresSafeAreaEdges: .top)
        .environment(\.colorScheme, .dark)
    }
}
extension InkHeader where Below == EmptyView {
    init(_ title: String, detail: String = "", small: Bool = false, @ViewBuilder actions: () -> Actions) {
        self.init(title, detail: detail, small: small, below: { EmptyView() }, actions: actions)
    }
}
extension InkHeader where Below == EmptyView, Actions == EmptyView {
    init(_ title: String, detail: String = "", small: Bool = false) { self.init(title, detail: detail, small: small, below: { EmptyView() }, actions: { EmptyView() }) }
}

/// A block's name, with an optional link on the right.
struct BlockTitle: View {
    let title: String
    var note: String? = nil
    var link: String? = nil
    var go: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Gap.small) {
            Text(title).font(.blockTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Gap.small)
            if let note { Text(note).font(.note).monospacedDigit().foregroundStyle(Theme.soft) }
            if let link, let go { Button(link, action: go).buttonStyle(.sheafLink).font(.lineStrong) }
        }
    }
}

/// The thin line between rows.
struct Rule: View {
    var strong = false
    var body: some View { Rectangle().fill(strong ? Theme.ink : Theme.hairline).frame(height: strong ? 2 : 1).accessibilityHidden(true) }
}

/// The filled button on ink.
struct SheafLightStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.lineStrong).foregroundStyle(Theme.deep).lineLimit(1)
            .padding(.horizontal, Gap.inside).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.cream.opacity(configuration.isPressed ? 0.8 : (enabled ? 1 : 0.45))))
            .contentShape(Rectangle())
    }
}
/// The outlined button on ink.
struct SheafInkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.lineStrong).foregroundStyle(.white.opacity(enabled ? 1 : 0.45)).lineLimit(1)
            .padding(.horizontal, Gap.inside).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(configuration.isPressed ? 0.15 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.45)))
            .contentShape(Rectangle())
    }
}
extension ButtonStyle where Self == SheafLightStyle { static var sheafLight: SheafLightStyle { SheafLightStyle() } }
extension ButtonStyle where Self == SheafInkStyle { static var sheafInk: SheafInkStyle { SheafInkStyle() } }

/// Something to write on: a ruled line, as on an index card.
struct SheafField: View {
    let prompt: String
    @Binding var text: String
    var onInk = false
    var icon: String? = "magnifyingglass"
    var body: some View {
        HStack(spacing: Gap.small) {
            if let icon { SheafIcons.sized(icon, 15).foregroundStyle(onInk ? Color.white : Theme.ink).accessibilityHidden(true) }
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(onInk ? Theme.onInk : Theme.soft))
                .textFieldStyle(.plain).font(.line).foregroundStyle(onInk ? Color.white : Color.primary)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: { SheafIcons.sized("xmark", 13).foregroundStyle(onInk ? Theme.onInk : Theme.soft).contentShape(Rectangle()) }
                    .buttonStyle(.plain).focusEffectDisabled().help("Clear").accessibilityLabel("Clear")
            }
        }
        .frame(height: 34)
        .overlay(alignment: .bottom) { Rectangle().fill(onInk ? Color.white.opacity(0.55) : Theme.ink).frame(height: 1.5) }
        .contentShape(Rectangle())
    }
}

/// A few choices. On a page they are the tabs of card dividers, the chosen one inked and standing on a line.
/// On ink they are words on a ruled line, like the filter and the menus beside them, the chosen one under a thick stroke.
struct SheafTabs<T: Hashable>: View {
    let options: [(value: T, title: String)]
    @Binding var selection: T
    var onInk = false
    var body: some View {
        HStack(alignment: .bottom, spacing: onInk ? 0 : 3) {
            ForEach(options, id: \.value) { o in
                let on = selection == o.value
                Button { selection = o.value } label: {
                    Group { if onInk { word(o.title, on) } else { tab(o.title, on) } }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled()
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .overlay(alignment: .bottom) { if !onInk { Rectangle().fill(Theme.tab).frame(height: 2) } }
        .animation(Motion.quick, value: selection)
    }
    private func word(_ title: String, _ on: Bool) -> some View {
        Text(title).font(.lineStrong).lineLimit(1).fixedSize().foregroundStyle(on ? Color.white : Theme.onInk)
            .padding(.horizontal, 12).frame(height: 34)
            .overlay(alignment: .bottom) { Rectangle().fill(on ? Color.white : Color.white.opacity(0.55)).frame(height: on ? 3 : 1.5) }
    }
    private func tab(_ title: String, _ on: Bool) -> some View {
        Text(title).font(.noteStrong).lineLimit(1).fixedSize().foregroundStyle(on ? Color.white : Theme.ink)
            .padding(.horizontal, Gap.small).frame(maxWidth: .infinity).frame(height: on ? 33 : 28)
            .background(on ? Theme.tab : Theme.sage, in: TabShape())
    }
}

/// A divider's tab: round shoulders, flat where it meets the page.
struct TabShape: Shape {
    var radius: CGFloat = 6
    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: radius).path(in: rect)
    }
}

/// A collection's name on a tab of its own cloth: its logo, its name, and a pencil to rename it.
/// Clicking the logo offers the others. Stands on a `ClothLine` of the same cloth.
struct ClothTab: View {
    @EnvironmentObject var state: AppState
    let name: String
    let cloth: Int
    /// The collection the logo belongs to; nil shows no logo.
    var collection: Cluster?
    var big = false
    let renameHelp: String
    let rename: () -> Void
    @State private var picking = false
    var body: some View {
        HStack(spacing: big ? 12 : 9) {
            if let c = collection, !c.label.isEmpty {
                Button { picking = true } label: { SheafIcons.sized(state.stamp(c.label).icon, big ? 24 : 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Choose a logo").accessibilityLabel("Logo: \(state.stamp(c.label).title). Choose another")
                    .popover(isPresented: $picking, arrowEdge: .bottom) { LogoPicker(collection: c) { picking = false } }
            }
            if let c = collection {
                EditableName(collection: c, font: .system(size: big ? 22 : 15, weight: .semibold)).tracking(big ? -0.3 : 0)
            } else {
                Text(name).font(.system(size: big ? 22 : 15, weight: .semibold)).tracking(big ? -0.3 : 0).lineLimit(1).truncationMode(.middle)
                    .contentShape(Rectangle()).onTapGesture(count: 2, perform: rename)
            }
            Button(action: rename) { SheafIcons.sized("pencil", big ? 16 : 13).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(renameHelp).accessibilityLabel(renameHelp)
        }
        .foregroundStyle(Look.lettering(cloth))
        .padding(.horizontal, big ? 20 : Gap.inside).frame(height: big ? 48 : 36)
        .background { ClothFill(index: cloth) }
        .clipShape(TabShape(radius: big ? 9 : 7))
    }
}

/// The preset logos, beside the book they go on. Pointing at one tries it on; clicking keeps it.
struct LogoPicker: View {
    @EnvironmentObject var state: AppState
    let collection: Cluster
    let done: () -> Void
    @State private var trying: BookStamp?
    var body: some View {
        let label = collection.label, now = state.stamp(label), cloth = state.cloth(collection.id)
        HStack(alignment: .top, spacing: Gap.panel) {
            Book(label: label, count: collection.memberIDs.count, cloth: cloth, logo: trying ?? now, width: 104)
            VStack(alignment: .leading, spacing: Gap.item) {
                Text("Choose a logo").font(.lineStrong).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 4), count: 8), spacing: 4) {
                    ForEach(BookStamp.allCases, id: \.self) { s in
                        Button { state.setStamp(s, for: label); done() } label: {
                            SheafIcons.sized(s.icon, 22)
                                .foregroundStyle(s == now ? Look.lettering(cloth) : Theme.ink)
                                .frame(width: 36, height: 36)
                                .background {
                                    if s == now { ClothFill(index: cloth) } else if s == trying { Theme.sage }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled()
                        .onHover { trying = $0 ? s : (trying == s ? nil : trying) }
                        .help(s.title).accessibilityLabel(s.title)
                        .accessibilityAddTraits(s == now ? [.isButton, .isSelected] : .isButton)
                    }
                }
                Button("Let Sheaf Choose") { state.setStamp(nil, for: label); done() }
                    .buttonStyle(.sheafLink).disabled(!state.hasChosenStamp(label))
                    .help("Go back to the logo that fits the name")
            }
        }
        .padding(Gap.panel)
        .fixedSize()
        .background(Theme.page)
    }
}

extension BookStamp {
    var icon: String { "stamp." + rawValue }
}

/// A real folder on the Mac, as a card folder. The ones every Mac has carry a mark: a screen for Desktop,
/// a page for Documents, an arrow for Downloads. `size` is its width.
struct FolderIcon: View {
    let path: String
    var size: CGFloat = 20

    static func emblem(_ path: String) -> String? {
        switch (path as NSString).lastPathComponent.lowercased() {
        case "desktop": return "folder.desktop"
        case "documents": return "folder.documents"
        case "downloads": return "folder.downloads"
        case "pictures", "photos": return "folder.pictures"
        case "movies", "videos": return "folder.movies"
        case "music": return "folder.music"
        case "com~apple~clouddocs", "icloud drive": return "folder.cloud"
        default: return nil
        }
    }

    var body: some View {
        let small = size < 30
        ZStack {
            Canvas { ctx, s in
                ctx.scaleBy(x: s.width / 100, y: s.width / 100)   // drawn on a sheet 100 by 82
                var back = Path()
                back.move(to: CGPoint(x: 4, y: 40)); back.addLine(to: CGPoint(x: 4, y: 12))
                back.addQuadCurve(to: CGPoint(x: 9, y: 7), control: CGPoint(x: 4, y: 7)); back.addLine(to: CGPoint(x: 35, y: 7))
                back.addQuadCurve(to: CGPoint(x: 40, y: 10), control: CGPoint(x: 38, y: 7)); back.addLine(to: CGPoint(x: 45, y: 16)); back.addLine(to: CGPoint(x: 91, y: 16))
                back.addQuadCurve(to: CGPoint(x: 96, y: 21), control: CGPoint(x: 96, y: 16)); back.addLine(to: CGPoint(x: 96, y: 40)); back.closeSubpath()
                ctx.fill(back, with: .color(Color(red: 0.435, green: 0.612, blue: 0.518)))
                if !small {
                    for (x, y) in [(11.0, 13.0), (14.0, 18.0)] {
                        let sheet = Path(CGRect(x: x, y: y, width: 75, height: 40))
                        ctx.fill(sheet, with: .color(.white)); ctx.stroke(sheet, with: .color(Theme.deep.opacity(0.25)), lineWidth: 1)
                    }
                }
                let front = Path(roundedRect: CGRect(x: 4, y: 27, width: 92, height: 52), cornerRadius: 5)
                ctx.fill(front, with: .color(Color(red: 0.663, green: 0.780, blue: 0.706)))
                ctx.fill(Path(CGRect(x: 7, y: 27, width: 86, height: 1.5)), with: .color(.white.opacity(0.4)))
            }
            if let e = Self.emblem(path) {
                SheafIcons.sized(e, (size * (small ? 0.5 : 0.31)).rounded()).foregroundStyle(Theme.deep).offset(y: size * 0.12)
            }
        }
        .frame(width: size, height: (size * 0.82).rounded())
        .accessibilityHidden(true)
    }
}

/// Found words marked in yellow inside a line of text. Reads the same in light and dark.
func marked(_ m: MentionLine) -> AttributedString {
    var name = AttributedString(m.match)
    name.backgroundColor = Theme.mark
    name.foregroundColor = Theme.markText
    return AttributedString(m.before) + name + AttributedString(m.after)
}

/// Marks each of `words` in `text`, whole words only.
func marked(_ text: String, words: [String]) -> AttributedString {
    var a = AttributedString(text)
    let useful = words.filter { $0.count > 2 }.map { NSRegularExpression.escapedPattern(for: $0) }
    guard !useful.isEmpty, let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(" + useful.joined(separator: "|") + ")(?![\\p{L}\\p{N}])", options: [.caseInsensitive]) else { return a }
    for m in re.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
        guard let r = Range(m.range, in: text), let ar = Range(r, in: a) else { continue }
        a[ar].backgroundColor = Theme.mark
        a[ar].foregroundColor = Theme.markText
    }
    return a
}

// MARK: Twine

extension GraphicsContext {
    /// A string between two things. `strength` 0...1 sets how thick it is.
    mutating func twine(_ path: Path, strength: Double, faded: Bool = false, lit: Bool = false) {
        let w = 2 + 5 * CGFloat(max(0, min(1, strength)))
        let old = opacity
        if faded { opacity = old * 0.35 }
        stroke(path, with: .color(Theme.twineEdge), style: StrokeStyle(lineWidth: w + 1.4, lineCap: .round))
        stroke(path, with: .color(lit ? Theme.mark : Theme.twine), style: StrokeStyle(lineWidth: w, lineCap: .round))
        // The twist.
        stroke(path, with: .color(Theme.twineEdge.opacity(0.45)), style: StrokeStyle(lineWidth: w * 0.72, lineCap: .butt, dash: [1, 4.5]))
        opacity = old
    }
}

/// What a menu on the dark green looks like closed.
struct InkMenuLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) { Text(text).font(.lineStrong).lineLimit(1); SheafIcons.sized("chevron.down", 12) }
            .foregroundStyle(.white)
            .frame(height: 34)
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.55)).frame(height: 1.5) }
            .contentShape(Rectangle())
    }
}
extension View {
    /// The words of an empty screen in ink and soft instead of the system's greys, which are too faint on paper.
    func readable() -> some View { foregroundStyle(Theme.ink, Theme.soft, Theme.soft) }
    /// Draws a Menu as its own label, without the system's button around it.
    func plainMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }
}
