import SwiftUI
import SheafCore

/// What an empty screen shows while Sheaf is still reading, sorting or naming: something true about the folder, or something
/// worth knowing, instead of "nothing here". A new one every few seconds, or on a click.
struct WhileYouWait: View {
    @EnvironmentObject var state: AppState
    /// What will be here, in a few words.
    let coming: String
    @State private var facts: [String] = []
    @State private var at = 0

    private struct Card { let title: String, text: String }
    private var tips: [String] {
        ["Type @ in Search to open a collection or a person.",
         "Press Space on any file to look inside it.",
         "\(state.quickShortcutLabel) opens Sheaf's search from any app.",
         "Nothing on your Mac moves until you say so, and every move can be undone.",
         "Your files are read on this Mac. You could turn the Wi-Fi off once the AI is here."]
    }
    /// One about this folder, then one about Sheaf, for as long as there are both.
    private var cards: [Card] {
        var out: [Card] = []
        for i in 0..<max(facts.count, tips.count) {
            if i < facts.count { out.append(Card(title: "In your folder", text: facts[i])) }
            if i < tips.count { out.append(Card(title: "Good to know", text: tips[i])) }
        }
        return out
    }

    var body: some View {
        let list = cards, card = list[at % list.count]
        VStack(alignment: .leading, spacing: Gap.inside) {
            Text(coming).font(.line).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: Gap.small) {
                Text(card.title).font(.noteStrong).foregroundStyle(Theme.accent)
                Text(card.text).font(.system(size: 24, weight: .semibold)).tracking(-0.4).lineSpacing(3).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .id(at).transition(.opacity)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            Button("Another") { withAnimation(Motion.standard) { at += 1 } }.buttonStyle(.sheafLink).font(.lineStrong)
        }
        .padding(Gap.page).frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .task(id: state.filesRevision) {
            let files = state.files
            facts = await Task.detached(priority: .utility) { LibraryFacts.make(files) }.value
        }
        // Starts again after a click, so a card just asked for stays its full time.
        .task(id: at) {
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { withAnimation(Motion.standard) { at += 1 } }
        }
    }
}
