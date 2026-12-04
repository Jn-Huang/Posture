// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Posture",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: posture measurement, checks, reminders, settings. No AppKit, fully unit-tested.
        .target(name: "PostureCore"),
        // The menu bar app: camera and Vision, calibration window, notices.
        .executableTarget(name: "Posture", dependencies: ["PostureCore"]),
        .testTarget(name: "PostureCoreTests", dependencies: ["PostureCore"]),
    ]
)
