// swift-tools-version:5.9
// This package exists so the signal-processing core (PianoTuner/Core) can be
// unit-tested from the command line with `swift test`. The iOS app compiles
// the same source files directly.
import PackageDescription

let package = Package(
    name: "TunerCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "TunerCore", targets: ["TunerCore"])],
    targets: [
        .target(name: "TunerCore", path: "PianoTuner/Core"),
        .testTarget(name: "TunerCoreTests", dependencies: ["TunerCore"], path: "Tests/TunerCoreTests"),
    ]
)
