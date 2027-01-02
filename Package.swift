// swift-tools-version:5.10
import PackageDescription
import Foundation

let env = ProcessInfo.processInfo.environment
// Sheaf's core without a single Apple library, as it runs on Windows. On a Mac: SHEAF_PORTABLE=1 swift build --scratch-path .build-portable
#if os(macOS)
let portable = env["SHEAF_PORTABLE"] == "1"
#else
let portable = true
#endif
// Sparkle (MIT) provides optional in-app updates. Set SHEAF_NO_SPARKLE=1 to build
// without it (for example when offline); the app then simply has no updater.
let withSparkle = !portable && env["SHEAF_NO_SPARKLE"] == nil

let apple: [Target] = portable ? [] : [
    .executableTarget(
        name: "Sheaf",
        dependencies: ["SheafCore"] + (withSparkle ? [.product(name: "Sparkle", package: "Sparkle")] : []),
        path: "Sources/SheafApp"
    ),
]
let plain: [Target] = !portable ? [] : [
    .target(name: "CSheaf", cSettings: [.unsafeFlags(["-O2"])]),
    .target(name: "CSQLite", cSettings: [.define("SQLITE_ENABLE_FTS5"), .define("SQLITE_THREADSAFE", to: "1"), .define("SQLITE_DEFAULT_WAL_SYNCHRONOUS", to: "1"), .define("SQLITE_OMIT_LOAD_EXTENSION"), .unsafeFlags(["-O2"])]),
]

let package = Package(
    name: "Sheaf",
    platforms: [.macOS(.v14)],
    dependencies: withSparkle ? [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")] : [],
    targets: [
        .target(
            name: "SheafCore",
            dependencies: portable ? ["CSheaf", "CSQLite"] : [],
            swiftSettings: portable ? [.define("PORTABLE")] : [],
            linkerSettings: portable ? [] : [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "sheaf-cli", dependencies: ["SheafCore"], path: "Sources/SheafCLI", swiftSettings: portable ? [.define("PORTABLE")] : []),
        .testTarget(name: "SheafCoreTests", dependencies: ["SheafCore"], swiftSettings: portable ? [.define("PORTABLE")] : []),
    ] + apple + plain,
    swiftLanguageVersions: [.v5]
)
