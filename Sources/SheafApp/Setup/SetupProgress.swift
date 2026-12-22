import SwiftUI
import Charts
import SheafCore

/// One bar for everything first-run setup is fetching (Ollama and the models), so every screen shows the same thing.
struct SetupProgressBar: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let f = state.setupFraction { ProgressView(value: f).progressViewStyle(.sheafBar) }
            else { ProgressView().progressViewStyle(.sheafBar) }
            HStack {
                Text(state.setupLabel)
                Spacer()
                if let f = state.setupFraction { Text("\(Int((f * 100).rounded()))%").monospacedDigit() }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Bottom-right pill that shows setup progress anywhere in the app, including after the first-run screens close.
struct SetupPill: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 10) {
            if let message = state.setupError {
                SIcon("exclamationmark.triangle.fill").foregroundStyle(Theme.rustText)
                Text("AI setup stopped").font(.callout).help(message)
                Button("Try Again") { state.startSetup() }.controlSize(.small)
            } else {
                ProgressView(value: state.setupFraction ?? 0).progressViewStyle(.circular).controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.setupLabel).font(.callout)
                    Text("\(Int(((state.setupFraction ?? 0) * 100).rounded()))%")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

/// What a folder holds as a stack of cloths: the more files of a kind, the thicker its band.
struct KindBreakdown: View {
    let files: [FileRecord]
    var height: CGFloat = 190

    struct Slice: Identifiable { let kind: OverviewView.Kind; let count: Int; let bytes: Int64; var id: String { kind.rawValue } }

    var slices: [Slice] {
        let groups = Dictionary(grouping: files, by: OverviewView.kind)
        return OverviewView.Kind.allCases.compactMap { k -> Slice? in
            guard let l = groups[k], !l.isEmpty else { return nil }
            return Slice(kind: k, count: l.count, bytes: l.reduce(Int64(0)) { $0 + $1.size })
        }
        .sorted { $0.count > $1.count }
    }

    var body: some View {
        let all = slices
        let total = CGFloat(max(1, all.reduce(0) { $0 + $1.count }))
        // Every band is tall enough for its words; what is left is shared out by the number of files.
        let row: CGFloat = 24, spare = max(0, height - row * CGFloat(all.count))
        VStack(spacing: 4) {
            ForEach(all) { slice in
                HStack(spacing: Gap.inside) {
                    ClothFill(index: OverviewView.kindCloth[slice.kind] ?? 0)
                        .frame(maxWidth: .infinity)
                    HStack(spacing: Gap.small) {
                        Text(slice.kind.rawValue).lineLimit(1)
                        Spacer(minLength: Gap.hair)
                        Text("\(slice.count)").monospacedDigit().fontWeight(.semibold)
                        Text(ByteCountFormatter.string(fromByteCount: slice.bytes, countStyle: .file))
                            .foregroundStyle(.secondary).monospacedDigit().lineLimit(1).frame(width: 68, alignment: .trailing)
                    }
                    .font(.system(size: 13)).frame(width: 236)
                }
                .frame(height: row + spare * CGFloat(slice.count) / total)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Space Sheaf can free with no AI: exact duplicates and installers for apps already installed.
/// Everything goes to the Trash, so it can be put back.
struct QuickWinsCard: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Group {
            if let q = state.quickWins {
                if q.isEmpty {
                    Label("No duplicates or leftover installers found in \(q.checked) files.", systemImage: "checkmark.seal")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ByteCountFormatter.string(fromByteCount: q.reclaimableBytes, countStyle: .file))
                                .font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("you can clear right now").foregroundStyle(.secondary)
                        }
                        if !q.duplicates.isEmpty {
                            let n = q.duplicates.reduce(0) { $0 + $1.extras.count }
                            Label("\(n) extra cop\(n == 1 ? "y" : "ies") of files you already have, \(ByteCountFormatter.string(fromByteCount: q.duplicateBytes, countStyle: .file))", systemImage: "doc.on.doc")
                                .font(.callout)
                        }
                        if !q.installers.isEmpty {
                            Label("\(q.installers.count) installer\(q.installers.count == 1 ? "" : "s") for apps already installed, \(ByteCountFormatter.string(fromByteCount: q.installerBytes, countStyle: .file))", systemImage: "shippingbox")
                                .font(.callout)
                        }
                        HStack(spacing: 10) {
                            Button("Move to Trash") { state.trashQuickWins() }.buttonStyle(.sheafSecondary)
                            Text("One copy of each stays. You can put everything back.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if let p = state.quickWinsProgress, p.total > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(p.done), total: Double(p.total)).progressViewStyle(.sheafBar)
                    Text("Comparing files that look alike: \(p.done) of \(p.total)").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Label("Looking for duplicates and old installers", systemImage: "magnifyingglass").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
        .task { state.findQuickWins() }
    }
}
