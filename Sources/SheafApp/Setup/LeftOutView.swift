import SwiftUI
import AppKit
import SheafCore

/// The folders and kinds of file Sheaf leaves out, in one window of a fixed size: long lists scroll in here, and Settings
/// keeps a single row however many there are. Nothing changes until Save, so several changes make one new read.
struct LeftOutView: View {
    private enum Page: Hashable { case folders, types }
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.folders
    @State private var folders: [String]
    @State private var types: [String]
    @State private var typed = ""
    @State private var problem = ""

    init(folders: [String], types: [String]) {
        _folders = State(initialValue: folders); _types = State(initialValue: types)
    }

    /// Kinds people rarely want left out are not offered. They can still be typed.
    private static let everyday: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "csv", "rtf", "pages", "numbers", "key",
                                                "epub", "eml", "jpg", "jpeg", "png", "heic", "heif"]
    private var offered: [(type: String, count: Int)] {
        Dictionary(grouping: state.files.map { $0.ext.lowercased() }.filter { !$0.isEmpty && !Self.everyday.contains($0) && !types.contains($0) }) { $0 }
            .map { ($0.key, $0.value.count) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(12).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text("Left out of Sheaf").font(.system(size: 22, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text("Not read, grouped or moved. The files stay where they are on your Mac.").font(.line).foregroundStyle(.secondary)
            }
            SheafTabs(options: [(Page.folders, count("Folders", folders.count)), (Page.types, count("File types", types.count))], selection: $page)
            Group { if page == .folders { folderList } else { typeList } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: Gap.small) {
                Text(problem).font(.note).foregroundStyle(Theme.rustText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Gap.small)
                Button("Cancel") { dismiss() }.buttonStyle(.sheafSecondary).keyboardShortcut(.cancelAction)
                Button("Save") { save() }.buttonStyle(.sheafPrimary)
            }
        }
        .padding(Gap.panel)
        .frame(width: 540, height: 480)
        .background(Theme.page).tint(Theme.accent)
        .onChange(of: page) { problem = "" }
    }

    private func count(_ title: String, _ n: Int) -> String { n == 0 ? title : "\(title) \(n)" }

    private var folderList: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            Button("Add Folder…") { chooseFolders() }.buttonStyle(.sheafSecondary)
            if folders.isEmpty {
                Text("No folders yet. Add one to leave out everything in it.").font(.line).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(folders, id: \.self) { path in
                            HStack(spacing: Gap.item) {
                                FolderIcon(path: path, size: 24).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((path as NSString).lastPathComponent).font(.line).lineLimit(1).truncationMode(.middle)
                                    Text(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath).font(.note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: Gap.small)
                                remove("Read \((path as NSString).lastPathComponent) again") { folders.removeAll { $0 == path } }
                            }
                            .frame(height: 46).help(path)
                            Rule()
                        }
                    }
                    .padding(.trailing, Gap.item)
                }
            }
        }
    }

    private var typeList: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            HStack(spacing: Gap.item) {
                SheafField(prompt: "File ending, such as .dmg or .zip", text: $typed, icon: nil).onSubmit { _ = addTyped() }
                Button("Add") { _ = addTyped() }.buttonStyle(.sheafSecondary).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.inside) {
                    if !types.isEmpty {
                        FlowLayout(spacing: Gap.small) {
                            ForEach(types, id: \.self) { t in
                                HStack(spacing: 6) {
                                    Text(".\(t)").font(.lineStrong).lineLimit(1)
                                    remove("Read .\(t) files again") { types.removeAll { $0 == t } }
                                }
                                .padding(.leading, 10).padding(.trailing, 4).frame(height: 28).background(Theme.sage, in: Capsule())
                            }
                        }
                    }
                    if !offered.isEmpty {
                        VStack(alignment: .leading, spacing: Gap.small) {
                            Text("In your library now. Click to leave out").font(.note).foregroundStyle(.secondary)
                            FlowLayout(spacing: Gap.small) {
                                ForEach(offered, id: \.type) { o in
                                    Button { add(o.type) } label: {
                                        HStack(spacing: 6) { Text(".\(o.type)"); Text("\(o.count)").monospacedDigit().foregroundStyle(.secondary) }
                                            .font(.line).padding(.horizontal, 10).frame(height: 28).overlay(Capsule().stroke(Theme.ink.opacity(0.35))).contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("Leave out .\(o.type), \(o.count) \(o.count == 1 ? "file" : "files")")
                                }
                            }
                        }
                    }
                    if state.skipCodeFiles {
                        Text("Code, databases, logs and build files are already left out by the switch in Settings.").font(.note).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, Gap.item)
            }
        }
    }

    private func remove(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { SheafIcons.sized("xmark", 12).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func add(_ type: String) { if !types.contains(type) { types = (types + [type]).sorted() } }

    /// Takes "dmg", ".DMG", "*.dmg" or several at once. False when something typed is not a file ending; that part stays to be corrected.
    private func addTyped() -> Bool {
        let parts = typed.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        let wrong = parts.filter { ScanPolicy.fileType($0) == nil }
        parts.compactMap(ScanPolicy.fileType).forEach(add)
        typed = wrong.joined(separator: " ")
        problem = wrong.isEmpty ? "" : "That is not a file ending. Try .dmg or .zip"
        return wrong.isEmpty
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Leave Out"
        guard panel.runModal() == .OK else { return }
        let whole = Set(state.roots.map(\.path)), picked = panel.urls.map { $0.standardizedFileURL.path }
        folders = Array(Set(folders + picked.filter { !whole.contains($0) })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        problem = picked.contains(where: whole.contains) ? "To stop reading a folder you added, remove it from Sheaf instead." : ""
    }

    private func save() {
        guard addTyped() else { page = .types; return }
        dismiss()
        state.leaveOut(folders: folders, types: types)
    }
}
