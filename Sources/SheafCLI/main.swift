import Foundation
import SheafCore

// Headless twin of the app: same core, used for scripting and end-to-end tests.
#if os(Windows)
setvbuf(stdout, nil, _IONBF, 0)        // Windows knows no "line by line", and ends the program when it is asked for that with no room
#else
setvbuf(stdout, nil, _IOLBF, 0)
#endif
var args = Array(CommandLine.arguments.dropFirst())
// The same override the app honours, so a test can never touch the real library by accident.
var dbPath = ProcessInfo.processInfo.environment["SHEAF_DB"].flatMap { $0.isEmpty ? nil : $0 } ?? Store.defaultPath()
if let i = args.firstIndex(of: "--db"), i + 1 < args.count {
    dbPath = args[i + 1]; args.removeSubrange(i...(i + 1))
}
guard let cmd = args.first else {
    print("usage: sheaf-cli [--db path] <add-root|scan|files|status> ...")
    exit(2)
}
let rest = Array(args.dropFirst())

func fail(_ m: String) -> Never { FileHandle.standardError.write((m + "\n").data(using: .utf8)!); exit(1) }

do {
    let store = try Store(path: dbPath)
    try await CLI(store: store).run(cmd, rest)
} catch {
    fail("error: \(error)")
}
