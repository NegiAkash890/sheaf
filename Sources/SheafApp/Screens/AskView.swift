import SwiftUI
import SheafCore

/// Ask your folder: a question in plain words, answered from your own files by the model on this Mac.
struct AskView: View {
    @EnvironmentObject var state: AppState
    @State private var question = ""
    @State private var asking = false
    @State private var turns: [Turn] = []
    @FocusState private var focused: Bool

    struct Turn: Identifiable { let id = UUID(); let question: String; var answer: String; var sources: [SearchHit]; var failed = false }

    static let examples = ["When does my passport expire?", "What was the total on my last electricity bill?",
                           "What did the landlord say about the deposit?", "Which insurance policy renews next?"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if turns.isEmpty && !asking {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ask your files").font(.title2.weight(.semibold))
                            Text("Answers come from your own documents, written by the model on this Mac. Nothing is sent anywhere.")
                                .foregroundStyle(.secondary)
                            ForEach(Self.examples, id: \.self) { ex in
                                Button { question = ex; submit() } label: {
                                    Label(ex, systemImage: "text.bubble").frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
                                }.buttonStyle(.plain)
                            }
                        }.padding(.top, 30)
                    }
                    ForEach(turns) { t in turn(t) }
                    if asking { HStack { ProgressView().controlSize(.small); Text("Reading your files").foregroundStyle(.secondary) } }
                }
                .padding(20).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }
            Divider()
            HStack(spacing: 8) {
                TextField("Ask anything about your files", text: $question).textFieldStyle(.roundedBorder).focused($focused)
                    .onSubmit(submit)
                Button("Ask", action: submit).buttonStyle(.sheafPrimary)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || asking)
            }
            .padding(12)
        }
        .navigationTitle("Ask")
        .onAppear { focused = true }
    }

    func turn(_ t: Turn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t.question).font(.headline)
            Text(t.answer).textSelection(.enabled).foregroundStyle(t.failed ? Color.red : Color.primary)
            if !t.sources.isEmpty {
                Text("From").font(.caption).foregroundStyle(.secondary)
                ForEach(t.sources) { h in
                    Button { state.selectedFileID = h.file.id } label: {
                        HStack(alignment: .top, spacing: 8) {
                            FileIcon(path: h.file.path, size: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.file.name).lineLimit(1).truncationMode(.middle)
                                Text(String(h.passage.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).prefix(140)))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    func submit() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking else { return }
        question = ""; asking = true
        let store = state.store, ai = state.ai
        Task {
            do {
                guard await ai.isRunning() else { throw AIError("The on-device model is not running. Open Settings to start it.") }
                let a = try await Task.detached { try await FolderAsker(store: store, ai: ai).ask(q) }.value
                turns.append(Turn(question: q, answer: a.text, sources: a.sources))
            } catch {
                turns.append(Turn(question: q, answer: "\(error)", sources: [], failed: true))
            }
            asking = false
        }
    }
}
