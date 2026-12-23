// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Bryathlon",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure protocol code (parsing, command bytes). No Bluetooth, so it is unit-testable.
        .target(name: "TrainerCore"),
        // The SwiftUI app. Run it through scripts/make-app.sh so macOS grants Bluetooth.
        .executableTarget(name: "Bryathlon", dependencies: ["TrainerCore"]),
        // Parser checks: `swift run CoreChecks` (Swift Testing needs full Xcode, so plain asserts).
        .executableTarget(name: "CoreChecks", dependencies: ["TrainerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
