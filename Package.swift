// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    // Portable core without Apple frameworks: beat detection and clock model.
    .target(name: "BeatEngine"),
    // Command-line tool to check the detection on a WAV file.
    .executableTarget(name: "beatcheck", dependencies: ["BeatEngine"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "Tactus", dependencies: ["BeatEngine"]))
#endif

let package = Package(name: "Tactus", platforms: [.macOS(.v13)], targets: targets)
