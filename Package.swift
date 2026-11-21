// swift-tools-version:5.9
import PackageDescription

// Layout (docs/LINUX.md): UThemeCore is everything platform-neutral, UThemeMac and
// UThemeLinux are each OS's system integration, UThemeKit re-exports them and picks the
// platform at start-up. The platform targets build everywhere, so `swift test` covers the
// macOS integrations (through fake runners) on Linux too.
let package = Package(
    name: "utheme",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UThemeKit", targets: ["UThemeKit"]),
        .executable(name: "utheme", targets: ["utheme"]),
        .executable(name: "UThemeApp", targets: ["UThemeApp"]),
    ],
    targets: [
        .target(
            name: "UThemeCore",
            resources: [.copy("Resources/themes"), .copy("Resources/adapters")]
        ),
        .target(name: "UThemeMac", dependencies: ["UThemeCore"]),
        .target(name: "UThemeLinux", dependencies: ["UThemeCore"]),
        .target(name: "UThemeKit", dependencies: ["UThemeCore", "UThemeMac", "UThemeLinux"]),
        .executableTarget(name: "utheme", dependencies: ["UThemeKit"]),
        .executableTarget(name: "UThemeApp", dependencies: ["UThemeKit"]),
        .testTarget(
            name: "UThemeKitTests",
            dependencies: ["UThemeKit", "UThemeCore", "UThemeMac", "UThemeLinux"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
