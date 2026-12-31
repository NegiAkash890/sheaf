import SwiftUI
import UniformTypeIdentifiers
import SheafCore
import AppKit

/// Shared drawing for the Sheaf mark, plus a few small view helpers. The interface
/// otherwise uses standard macOS controls, colours and the system accent.
enum Theme {
    /// The Sheaf green, for things that are filled with it: white lettering has to read on it. For words and icons in green, see `link`.
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.20, green: 0.49, blue: 0.39, alpha: 1)
            : NSColor(srgbRed: 0.16, green: 0.43, blue: 0.34, alpha: 1)
    })
    // Words must stand out from every background they are used on, in light and in dark (4.5 to 1 or more).
    // `scripts/check-contrast.py` works it out from the numbers in this file.
    /// Green words and icons: links, ticks, the way back up.
    static let link = adaptive((0.120, 0.375, 0.290), (0.530, 0.820, 0.710))
    /// Quiet words: counts, dates, what is less important. macOS's own grey is too pale on paper.
    static let soft = adaptive((0.330, 0.385, 0.355), (0.700, 0.750, 0.725))

    /// Adaptive colour from a light and a dark sRGB value.
    static func adaptive(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let d = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = d ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    /// Warm off-white page, sage sidebar, white cards: the Quiet Botanical look of the website.
    static let page = adaptive((0.980, 0.969, 0.941), (0.110, 0.122, 0.118))
    static let sidebar = adaptive((0.882, 0.918, 0.875), (0.133, 0.157, 0.145))
    static let card = adaptive((1, 1, 1), (0.153, 0.173, 0.165))
    /// The table the books of the Graph lie on.
    static let board = adaptive((0.812, 0.878, 0.827), (0.137, 0.184, 0.165))
    /// Selected sidebar row and other soft green fills.
    static let sage = adaptive((0.812, 0.878, 0.827), (0.20, 0.30, 0.26))
    /// Deep green for titles and selected text.
    static let ink = adaptive((0.055, 0.231, 0.188), (0.78, 0.90, 0.84))

    /// The dark green of the band at the top of every screen, and of whatever is chosen. The same in light and dark.
    static let deep = Color(red: 0.055, green: 0.231, blue: 0.188)
    /// A chosen divider tab, and the line it stands on.
    static let tab = adaptive((0.055, 0.231, 0.188), (0.176, 0.396, 0.325))
    /// A line of text on the dark green.
    static let onInk = Color(red: 0.780, green: 0.855, blue: 0.812)
    /// Book labels, and the filled button on the dark green.
    static let cream = Color(red: 0.984, green: 0.969, blue: 0.925)
    static let labelNote = Color(red: 0.306, green: 0.361, blue: 0.333)
    static let hairline = adaptive((0.863, 0.847, 0.792), (0.24, 0.27, 0.255))
    /// Yellow means a question for you, or the words that were found. Nothing else is yellow.
    static let mark = Color(red: 0.965, green: 0.890, blue: 0.651)
    static let markText = Color(red: 0.122, green: 0.169, blue: 0.149)
    /// Rust means the date has passed.
    static let rust = Color(red: 0.639, green: 0.231, blue: 0.122)
    static let rustText = adaptive((0.600, 0.210, 0.110), (0.950, 0.660, 0.560))
    static let leafGreen = Color(red: 0.161, green: 0.431, blue: 0.341)
    static let twine = Color(red: 0.851, green: 0.796, blue: 0.639)
    static let twineEdge = Color(red: 0.549, green: 0.498, blue: 0.369)

    /// The menu bar icon: the app icon's three circles in full colour.
    static var menuBarIcon: NSImage { MenuBarMark.image }
}

/// A file: photos show themselves, apps keep their own icon, everything else is a sheet with its kind on it.
struct FileIcon: View {
    let path: String
    var size: CGFloat = 18
    @State private var loaded: NSImage?
    private var isPhoto: Bool { TextExtractor.isImage(path: path, uti: nil) }
    var body: some View {
        // Photos show a small picture of themselves, like Finder; everything else its file icon.
        // The picture is made off the main thread, so scrolling never waits on a file being decoded.
        Group {
            if isPhoto, let thumb = loaded ?? GraphThumbnails.shared.cached(path) {
                Image(nsImage: thumb).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: max(1, size * 0.04)))
            } else if IconCache.keepsOwnIcon(path) {
                Image(nsImage: IconCache.icon(path)).resizable().interpolation(.high).frame(width: size, height: size)
            } else {
                PageIcon(ext: (path as NSString).pathExtension, size: size)
            }
        }
        .task(id: path) {
            guard isPhoto, loaded == nil, GraphThumbnails.shared.cached(path) == nil else { return }
            loaded = await GraphThumbnails.shared.load(path)
        }
    }
}

/// File icons, looked up once per kind of file instead of once per row per redraw.
enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()
    private static let own: Set<String> = ["app", "bundle", "framework", "pkg", "prefpane", "appex", "xpc", "plugin", "saver", "workflow"]
    /// Apps, disk images and the like are known by their own icons.
    static func keepsOwnIcon(_ path: String) -> Bool { own.contains((path as NSString).pathExtension.lowercased()) }
    static func icon(_ path: String) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        // Folders, apps and files with no extension can carry their own icon; the rest share their type's.
        let shared = !ext.isEmpty && !own.contains(ext)
        let key = (shared ? "ext:" + ext : "path:" + path) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img = shared
            ? NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
            : NSWorkspace.shared.icon(forFile: path)
        cache.setObject(img, forKey: key)
        return img
    }
}

/// Marks a row as the file Space will preview while the pointer is over it.
/// It reaches AppState without observing it, so a list's rows are not redrawn every time anything in the app changes.
struct PreviewOnHover: ViewModifier {
    let id: Int64
    func body(content: Content) -> some View {
        content.onHover { inside in
            guard let state = AppState.current else { return }
            if inside { state.hoveredFileID = id } else if state.hoveredFileID == id { state.hoveredFileID = nil }
        }
    }
}
extension View { func previewOnHover(_ id: Int64) -> some View { modifier(PreviewOnHover(id: id)) } }

/// A collection's small book and name, as plain text.
struct GroupPill: View {
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            SmallBook(color: color, size: 16)
            Text(label.isEmpty ? "Name?" : label).lineLimit(1).foregroundStyle(label.isEmpty ? .secondary : .primary)
        }
    }
}

enum Palette {
    /// The cloth a collection is bound in: twelve of them, then round again. The name is always beside it.
    static func color(_ i: Int) -> Color { Look.cloth(i) }
}


/// The symbol for a kind of name: a person, a place, an organisation, or anything else.
func nameIcon(_ type: String) -> String {
    let t = type.lowercased()
    if t.contains("person") || t.contains("people") { return "person.crop.circle" }
    if t.contains("place") || t.contains("location") || t.contains("city") || t.contains("country") || t.contains("address") { return "mappin.circle" }
    if t.contains("org") || t.contains("company") || t.contains("business") { return "building.2" }
    if t.contains("product") { return "shippingbox" }
    return "tag"
}

/// The filled symbol drawn inside a name's node on the Graph.
func nameGlyph(_ type: String) -> String {
    switch nameIcon(type) {
    case "person.crop.circle": return "person.fill"
    case "mappin.circle": return "mappin"
    case "building.2": return "building.2.fill"
    case "shippingbox": return "shippingbox.fill"
    default: return "tag.fill"
    }
}

/// A name that leads somewhere: a collection with its small book, or a person, place or thing with its seal.
/// The one being shown is underlined.
struct TagButton: View {
    let text: String
    var icon: String? = nil
    var count: Int? = nil
    var tint: Color = Theme.accent
    var selected = false
    var help: String? = nil
    var font: Font = .callout
    let action: () -> Void
    @State private var hovering = false

    private static let seals: [String: String] = ["person.crop.circle": "person", "person.fill": "person", "mappin.circle": "place", "map.fill": "place",
                                                  "building.2": "organisation", "shippingbox": "product", "shippingbox.fill": "product", "tag": "thing"]

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if icon == "circle.fill" || icon == "square.stack.3d.up" {
                    SmallBook(color: tint, size: 16)
                } else if let icon, let kind = Self.seals[icon] {
                    Seal(name: text, type: kind, size: 22)
                } else if let icon { SIcon(icon).font(.note).foregroundStyle(Theme.soft) }
                Text(text).fontWeight(.medium).lineLimit(1).underline(hovering || selected)
                if let count { Text("\(count)").monospacedDigit().foregroundStyle(Theme.soft) }
            }
            .font(font)
            .foregroundStyle(Theme.ink)
            .padding(.trailing, Gap.small).padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help ?? text)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}


/// A white symbol on a small coloured square, the way System Settings shows its sections.
struct TintedIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 20
    var body: some View {
        SIcon(symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(tint.gradient))
    }
}


/// A plain sheet to put things on: a thin line around it, no shadow.
struct SheafCard: ViewModifier {
    var radius: CGFloat = 4
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Theme.hairline))
    }
}
extension View { func sheafCard(radius: CGFloat = 4) -> some View { modifier(SheafCard(radius: radius)) } }


/// Every animation in the app comes from here, so they stay short, match each other, and switch off
/// when the Mac's "Reduce motion" setting is on. Only opacity, offset and scale are animated: those are
/// drawn by the GPU and never re-run layout for a whole screen.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var quick: Animation? { reduced ? nil : .easeOut(duration: 0.16) }
    static var standard: Animation? { reduced ? nil : .easeOut(duration: 0.24) }
    static var spring: Animation? { reduced ? nil : .spring(response: 0.32, dampingFraction: 0.86) }
}

/// Fades a screen in once when it appears. Costs one opacity animation on the new screen only.
struct FadeIn: ViewModifier {
    @State private var on = Motion.reduced
    func body(content: Content) -> some View {
        content.opacity(on ? 1 : 0).onAppear { withAnimation(Motion.quick) { on = true } }
    }
}

/// Text links in the Sheaf green instead of the system blue.
struct SheafLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Theme.link).opacity(configuration.isPressed ? 0.6 : 1)
    }
}
extension ButtonStyle where Self == SheafLinkStyle { static var sheafLink: SheafLinkStyle { SheafLinkStyle() } }


/// Plain words with an icon, on a green or yellow strip.
struct SheafStripStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Strip(configuration: configuration) }
    private struct Strip: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        var body: some View {
            configuration.label.font(.lineStrong).lineLimit(1).fixedSize().foregroundStyle(Theme.ink).opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 4).fill(hover && enabled ? Theme.page.opacity(0.55) : Color.clear))
                .contentShape(Rectangle()).onHover { hover = $0 }
        }
    }
}
extension ButtonStyle where Self == SheafStripStyle { static var sheafStrip: SheafStripStyle { SheafStripStyle() } }

/// The main button: Sheaf green, white text, always drawn the same whether or not the window is active.
struct SheafPrimaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label.fontWeight(.medium).foregroundStyle(.white).lineLimit(1).fixedSize()      // a button never folds its words
            .font(small ? .callout : .body)
            .padding(.horizontal, small ? 11 : 16).padding(.vertical, small ? 4 : 7)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accent.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
/// The quieter button next to it.
struct SheafSecondaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label.foregroundStyle(Theme.ink.opacity(enabled ? 1 : 0.4)).lineLimit(1).truncationMode(.middle)
            .font(small ? .callout : .body)
            .padding(.horizontal, small ? 11 : 14).padding(.vertical, small ? 4 : 7)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ink.opacity(0.4)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
/// The same box around something that opens a menu, so it stands beside the buttons as one of them.
struct MenuBox: View {
    let title: String
    var body: some View {
        HStack(spacing: 6) { Text(title); SheafIcons.sized("chevron.down", 11) }
            .font(.body).foregroundStyle(Theme.ink).lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ink.opacity(0.4)))
            .contentShape(Rectangle())
    }
}
extension ButtonStyle where Self == SheafPrimaryStyle { static var sheafPrimary: SheafPrimaryStyle { SheafPrimaryStyle() } }
extension ButtonStyle where Self == SheafSecondaryStyle { static var sheafSecondary: SheafSecondaryStyle { SheafSecondaryStyle() } }


/// A slim green progress bar, so progress carries the Sheaf accent instead of the system blue.
struct SheafBarStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        Group {
            if let f = configuration.fractionCompleted {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.sage.opacity(0.75))
                        Rectangle().fill(Theme.accent).frame(width: max(6, g.size.width * min(max(f, 0), 1)))
                            .animation(.easeOut(duration: 0.3), value: f)
                    }
                }
            } else {
                TimelineView(.animation) { tl in
                    GeometryReader { g in
                        let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        let w = g.size.width * 0.3
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Theme.sage.opacity(0.75))
                            Rectangle().fill(Theme.accent).frame(width: w).offset(x: (g.size.width + w) * phase - w)
                        }
                        .clipped()
                    }
                }
            }
        }
        .frame(height: 6)
    }
}

extension ProgressViewStyle where Self == SheafBarStyle {
    static var sheafBar: SheafBarStyle { SheafBarStyle() }
}
