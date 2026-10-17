// swift-tools-version:5.9
import PackageDescription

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
            name: "UThemeKit",
            resources: [.copy("Resources/themes"), .copy("Resources/adapters")]
        ),
        .executableTarget(name: "utheme", dependencies: ["UThemeKit"]),
        .executableTarget(name: "UThemeApp", dependencies: ["UThemeKit"]),
        .testTarget(
            name: "UThemeKitTests",
            dependencies: ["UThemeKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
