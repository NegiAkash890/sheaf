// swift-tools-version:5.10
import PackageDescription
import Foundation

// Sparkle (MIT) provides optional in-app updates. Set SHEAF_NO_SPARKLE=1 to build
// without it (for example when offline); the app then simply has no updater.
let withSparkle = ProcessInfo.processInfo.environment["SHEAF_NO_SPARKLE"] == nil

let package = Package(
    name: "Sheaf",
    platforms: [.macOS(.v14)],
    dependencies: withSparkle ? [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")] : [],
    targets: [
        .target(
            name: "SheafCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "Sheaf",
            dependencies: ["SheafCore"] + (withSparkle ? [.product(name: "Sparkle", package: "Sparkle")] : []),
            path: "Sources/SheafApp"
        ),
        .executableTarget(name: "sheaf-cli", dependencies: ["SheafCore"], path: "Sources/SheafCLI"),
        .testTarget(name: "SheafCoreTests", dependencies: ["SheafCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
