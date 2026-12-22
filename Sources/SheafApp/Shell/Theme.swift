import SwiftUI
import UniformTypeIdentifiers
import SheafCore
import AppKit

/// Shared drawing for the Sheaf mark, plus a few small view helpers. The interface
/// otherwise uses standard macOS controls, colours and the system accent.
enum Theme {
    /// The Sheaf green: deeper in the light appearance, a little brighter in the dark one so it stays readable.
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.25, green: 0.57, blue: 0.46, alpha: 1)
            : NSColor(srgbRed: 0.16, green: 0.43, blue: 0.34, alpha: 1)
    })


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
    static let sidebar = adaptive((0.914, 0.941, 0.906), (0.133, 0.157, 0.145))
    static let card = adaptive((1, 1, 1), (0.153, 0.173, 0.165))
    /// Selected sidebar row and other soft green fills.
    static let sage = adaptive((0.812, 0.878, 0.827), (0.20, 0.30, 0.26))
    /// Deep green for titles and selected text.
    static let ink = adaptive((0.055, 0.231, 0.188), (0.78, 0.90, 0.84))

    /// The menu bar icon: the app icon's three circles in full colour.
    static var menuBarIcon: NSImage { MenuBarMark.image }
}

/// The real Finder icon for a file.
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
                    .clipShape(RoundedRectangle(cornerRadius: max(2, size * 0.18)))
            } else {
                Image(nsImage: IconCache.icon(path)).resizable().interpolation(.high).frame(width: size, height: size)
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

/// A group's colour dot and name, as plain text.
struct GroupPill: View {
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label.isEmpty ? "Naming" : label).lineLimit(1).foregroundStyle(label.isEmpty ? .secondary : .primary)
        }
    }
}

enum Palette {
    /// A distinct, even-toned colour for every group, however many there are.
    /// Hues picked by eye so neighbours never look alike: red, sky, amber, violet, green, magenta,
    /// orange, teal, blue, lime. Beyond ten, a quieter tone so the first ten stay the clearest.
    private static let hues: [Double] = [0.0, 0.57, 0.12, 0.76, 0.36, 0.89, 0.06, 0.48, 0.64, 0.22]
    static func color(_ i: Int) -> Color {
        if i < hues.count { return Color(hue: hues[i], saturation: 0.6, brightness: 0.88) }
        return Color(hue: (Double(i) * 0.6180339887).truncatingRemainder(dividingBy: 1), saturation: 0.42, brightness: 0.74)
    }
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

/// A clickable tag (a name, a group). It takes its colour when the pointer is over it, and is
/// filled with it while it is the one being shown, so it is always clear what was clicked.
struct TagButton: View {
    let text: String
    var icon: String? = nil
    var count: Int? = nil
    var tint: Color = Theme.accent
    var selected = false
    var help: String? = nil
    var font: Font = .caption
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if icon == "circle.fill" {
                    Circle().fill(selected ? Color.white : tint).frame(width: 7, height: 7)
                } else if let icon { SIcon(icon).font(.caption2).foregroundStyle(selected ? Color.white : tint) }
                Text(text).lineLimit(1)
                if let count { Text("\(count)").monospacedDigit().opacity(0.7) }
            }
            .font(font)
            .foregroundStyle(selected ? Color.white : (hovering ? tint : Color.primary))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(selected ? tint : tint.opacity(hovering ? 0.2 : 0.09)))
            .overlay(Capsule().stroke(tint.opacity(selected ? 0 : (hovering ? 0.7 : 0.28)), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: selected)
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


/// A white, softly shadowed, rounded panel, as in the website mockup.
struct SheafCard: ViewModifier {
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.primary.opacity(0.06)))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
    }
}
extension View { func sheafCard(radius: CGFloat = 14) -> some View { modifier(SheafCard(radius: radius)) } }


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
        configuration.label.foregroundStyle(Theme.accent).opacity(configuration.isPressed ? 0.6 : 1)
    }
}
extension ButtonStyle where Self == SheafLinkStyle { static var sheafLink: SheafLinkStyle { SheafLinkStyle() } }


/// The main button: Sheaf green, white text, always drawn the same whether or not the window is active.
struct SheafPrimaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini, large = size == .large
        configuration.label.fontWeight(large ? .semibold : .medium).foregroundStyle(.white)
            .font(small ? .callout : (large ? .line : .body))
            .padding(.horizontal, small ? 11 : (large ? Gap.panel : 16)).padding(.vertical, small ? 4 : (large ? 11 : 7))
            .background(Capsule().fill(Theme.accent.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
/// The quieter button next to it.
struct SheafSecondaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini, large = size == .large
        configuration.label.fontWeight(large ? .semibold : .regular).foregroundStyle(Theme.ink.opacity(enabled ? 1 : 0.4))
            .font(small ? .callout : (large ? .line : .body))
            .padding(.horizontal, small ? 11 : (large ? Gap.panel : 14)).padding(.vertical, small ? 4 : (large ? 11 : 7))
            .background(Capsule().fill(Theme.card))
            .overlay(Capsule().stroke(Color.primary.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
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
                        Capsule().fill(Theme.sage.opacity(0.75))
                        Capsule().fill(Theme.accent).frame(width: max(6, g.size.width * min(max(f, 0), 1)))
                            .animation(.easeOut(duration: 0.3), value: f)
                    }
                }
            } else {
                TimelineView(.animation) { tl in
                    GeometryReader { g in
                        let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        let w = g.size.width * 0.3
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.sage.opacity(0.75))
                            Capsule().fill(Theme.accent).frame(width: w).offset(x: (g.size.width + w) * phase - w)
                        }
                        .clipShape(Capsule())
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
