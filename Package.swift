// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Periphery",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Periphery", targets: ["Periphery"]),
    ],
    targets: [
        // Pure Foundation logic (iCal parsing, recurrence, meeting links). No UI, fully testable.
        .target(name: "PeripheryCore"),
        // The AppKit/SwiftUI widget app.
        .executableTarget(name: "Periphery", dependencies: ["PeripheryCore"]),
        // Tests for PeripheryCore, as a plain executable (`just test`) so they run without Xcode.
        .executableTarget(name: "CoreChecks", dependencies: ["PeripheryCore"], path: "Tests/CoreChecks"),
    ]
)
