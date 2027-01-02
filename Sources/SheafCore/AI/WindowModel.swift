#if PORTABLE
import Foundation

/// The language model that comes with Windows, in the browser engine the window is drawn with. Only the window can reach it, so the core asks the
/// window to write and waits for the answer. It stands where Apple Intelligence stands on a Mac, and runs on this computer.
public final class WindowModel: @unchecked Sendable {
    public static let shared = WindowModel()
    private let lock = NSLock()
    private var ask: (([String: Any]) -> Void)?, ready = false, next = 1
    private var waiting: [Int: CheckedContinuation<String, Error>] = [:]

    public var isReady: Bool { lock.lock(); defer { lock.unlock() }; return ready && ask != nil }
    /// The window says whether the model is there, and how to ask it.
    func set(ready: Bool, ask: @escaping ([String: Any]) -> Void) { lock.lock(); self.ready = ready; self.ask = ask; lock.unlock() }

    func write(system: String, user: String, schema: [String: Any]?, most: Int, patience: Double = 120) async throws -> String {
        try await withCheckedThrowingContinuation { c in
            lock.lock()
            guard ready, let ask else { lock.unlock(); return c.resume(throwing: AIError("The model in Windows is not ready.")) }
            let n = next; next += 1; waiting[n] = c
            lock.unlock()
            var q: [String: Any] = ["event": "write", "n": n, "system": system, "user": user, "most": most]
            if let schema { q["schema"] = schema }
            ask(q)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
                self?.wrote(n, nil)
            }
        }
    }
    /// The window's answer. Nil when it could not write.
    func wrote(_ n: Int, _ text: String?) {
        lock.lock(); let c = waiting.removeValue(forKey: n); lock.unlock()
        if let text, !text.isEmpty { c?.resume(returning: text) } else { c?.resume(throwing: AIError("The model in Windows did not answer.")) }
    }
    /// The object in an answer, without the words or the fence some models put around it.
    static func object(in answer: String) -> [String: Any]? {
        guard let a = answer.firstIndex(of: "{"), let b = answer.lastIndex(of: "}"), a < b else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(answer[a...b].utf8))) as? [String: Any]
    }
}
#endif
