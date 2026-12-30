// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "jacket",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PodDB", targets: ["PodDB"]),
        .library(name: "PodDevice", targets: ["PodDevice"]),
        .library(name: "PodSync", targets: ["PodSync"]),
        .library(name: "PodDiagnostics", targets: ["PodDiagnostics"]),
        .library(name: "Convert", targets: ["Convert"]),
        .library(name: "Library", targets: ["Library"]),
        .library(name: "Navidrome", targets: ["Navidrome"]),
        .executable(name: "jacket", targets: ["JacketApp"]),
        .executable(name: "jacket-cli", targets: ["jacket-cli"]),
    ],
    targets: [
        .target(name: "PodDB"),
        .target(name: "PodDevice", dependencies: ["PodDB"]),
        .target(name: "Library"),
        .target(name: "Navidrome", dependencies: ["Library", "PodSync", "PodDB"]),
        .target(name: "Convert", dependencies: ["Library"]),
        .target(name: "PodSync", dependencies: ["PodDB", "PodDevice", "Convert", "Library"]),
        .target(name: "PodDiagnostics", dependencies: ["PodDB", "PodDevice", "PodSync"]),
        .executableTarget(name: "jacket-cli", dependencies: ["PodDB", "PodDevice", "PodSync", "PodDiagnostics", "Convert", "Library", "Navidrome"]),
        .target(name: "JacketModel", dependencies: ["PodDB", "PodDevice", "PodSync", "PodDiagnostics", "Convert", "Library", "Navidrome"]),
        .executableTarget(name: "JacketApp", dependencies: ["JacketModel", "PodDiagnostics"]),
        .target(name: "TestSupport", dependencies: ["PodDB", "PodDevice"], path: "Tests/TestSupport"),
        .testTarget(name: "PodDBTests", dependencies: ["PodDB", "TestSupport"], resources: [.copy("Fixtures")]),
        .testTarget(name: "PodDeviceTests", dependencies: ["PodDevice", "PodDB", "TestSupport"]),
        .testTarget(name: "PodDiagnosticsTests", dependencies: ["PodDiagnostics", "PodSync", "PodDevice", "PodDB", "TestSupport", "jacket-cli"]),
        .testTarget(name: "LibraryTests", dependencies: ["Library", "TestSupport"]),
        .testTarget(name: "NavidromeTests", dependencies: ["Navidrome", "Library", "PodSync", "PodDevice", "PodDB", "Convert", "TestSupport"]),
        .testTarget(name: "ConvertTests", dependencies: ["Convert", "Library", "TestSupport"]),
        .testTarget(name: "PodSyncTests", dependencies: ["PodSync", "PodDevice", "PodDB", "Convert", "Library", "TestSupport", "jacket-cli"]),
        .testTarget(name: "JacketModelTests", dependencies: ["JacketModel", "Navidrome", "PodSync", "PodDiagnostics", "PodDevice", "PodDB", "Convert", "Library", "TestSupport"]),
    ],
    swiftLanguageModes: [.v6]
)
