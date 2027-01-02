#if PORTABLE
import Foundation

/// Tells the app when something changes under the watched folders. This one looks every few seconds; the one that is told by Windows takes
/// its place there.
public final class FolderWatcher {
    private let onChange: ([String], Bool) -> Void
    private var timer: DispatchSourceTimer?
    private var paths: [String] = [], last: [String: Date] = [:]
    public init(onChange: @escaping ([String], Bool) -> Void) { self.onChange = onChange }
    deinit { stop() }

    /// The folders themselves and those in them, each with when it last changed: a file that comes or goes changes its folder.
    private func look() -> [String: Date] {
        var out: [String: Date] = [:]
        for r in paths {
            for d in [r] + (((try? FileManager.default.contentsOfDirectory(atPath: r)) ?? []).filter { !$0.hasPrefix(".") }.map { r + "/" + $0 }) {
                guard let a = try? FileManager.default.attributesOfItem(atPath: d), a[.type] as? FileAttributeType == .typeDirectory else { continue }
                out[d] = a[.modificationDate] as? Date
            }
        }
        return out
    }
    public func watch(_ new: [String]) {
        guard new.sorted() != paths else { return }
        stop(); paths = new.sorted()
        guard !paths.isEmpty else { return }
        last = look()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 3, repeating: 3)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = self.look(), changed = now.filter { self.last[$0.key] != $0.value }.map(\.key)
            self.last = now
            if !changed.isEmpty { self.onChange(changed, true) }
        }
        t.resume(); timer = t
    }
    public func stop() { timer?.cancel(); timer = nil; paths = [] }
}
#endif
