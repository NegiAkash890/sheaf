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
                Text("AI setup stopped").font(.note).help(message)
                Button("Try Again") { state.startSetup() }.buttonStyle(.sheafSecondary).controlSize(.small)
            } else if !state.settingUp, let w = state.fetching {
                let f = state.pulls[w.model].flatMap { $0 } ?? 0
                ProgressView(value: f).progressViewStyle(.sheafRing).controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Getting \(w.title)").font(.note)
                    Text("\(Int((f * 100).rounded()))%. Names improve by themselves.").font(.note).foregroundStyle(Theme.soft)
                }
            } else {
                ProgressView(value: state.setupFraction ?? 0).progressViewStyle(.sheafRing).controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.setupLabel).font(.note)
                    Text("\(Int(((state.setupFraction ?? 0) * 100).rounded()))%")
                        .font(.note).foregroundStyle(Theme.soft)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .modifier(FloatingCard())
    }
}

/// What a folder holds as a stack of cloths: the more files of a kind, the thicker its band.
struct KindBreakdown: View {
    let slices: [Glance.Slice]
    var height: CGFloat = 190

    var body: some View {
        let all = slices
        let total = CGFloat(max(1, all.reduce(0) { $0 + $1.count }))
        // Every band is tall enough for its words; what is left is shared out by the number of files.
        let row: CGFloat = 24, spare = max(0, height - row * CGFloat(all.count))
        VStack(spacing: 4) {
            ForEach(all) { slice in
                HStack(spacing: Gap.inside) {
                    ClothFill(index: slice.kind.cloth)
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
