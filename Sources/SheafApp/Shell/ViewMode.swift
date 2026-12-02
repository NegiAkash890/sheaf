import SwiftUI
import SheafCore

/// List or grid, remembered separately for each screen.
enum ViewMode: String { case list, grid }

struct ViewModePicker: View {
    @Binding var mode: ViewMode
    var body: some View {
        Picker("View", selection: $mode) {
            SheafIcons.sized("list.bullet", 15).tag(ViewMode.list).help("List")
            SheafIcons.sized("square.grid.2x2", 15).tag(ViewMode.grid).help("Grid")
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 80)
    }
}

/// A file as a card: its icon or photo thumbnail, name and a line of detail.
struct FileCard: View {
    @EnvironmentObject var state: AppState
    let file: FileRecord
    var detail: String = ""
    var body: some View {
        let selected = state.selectedFileID == file.id
        Button { state.selectedFileID = file.id } label: {
            VStack(spacing: 6) {
                FileIcon(path: file.path, size: 72).frame(height: 76)
                Text(file.name).font(.callout).lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity).padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(selected ? 0.12 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? Theme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

let gridColumns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)]
