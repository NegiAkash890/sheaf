import SwiftUI
import Charts
import SheafCore

/// Bottom-right pill that shows setup progress anywhere in the app, including after the first-run screens close.
struct SetupPill: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 10) {
            if let message = state.setupError {
                SIcon("exclamationmark.triangle.fill").foregroundStyle(Theme.rustText)
                Text("AI setup stopped").font(.callout).help(message)
                Button("Try Again") { state.startSetup() }.buttonStyle(.sheafSecondary).controlSize(.small)
            } else if !state.settingUp, let w = state.fetching {
                let f = state.pulls[w.model].flatMap { $0 } ?? 0
                ProgressView(value: f).progressViewStyle(.sheafRing).controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Getting \(w.title)").font(.callout)
                    Text("\(Int((f * 100).rounded()))%. Names improve by themselves.").font(.caption2).foregroundStyle(Theme.soft)
                }
            } else {
                ProgressView(value: state.setupFraction ?? 0).progressViewStyle(.sheafRing).controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.setupLabel).font(.callout)
                    Text("\(Int(((state.setupFraction ?? 0) * 100).rounded()))%")
                        .font(.caption2).foregroundStyle(Theme.soft)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .modifier(FloatingCard())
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
                            .foregroundStyle(Theme.soft).monospacedDigit().lineLimit(1).frame(width: 68, alignment: .trailing)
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
