// swift-tools-version: 5.9
import PackageDescription

// watchOS 9, not 10: packages that declare no watchOS version (WhoopStore, StrandCore) default to 9
// and depend on this one, and Xcode rejects a dependency whose minimum is above its dependant's.
let package = Package(
    name: "StrandTraining",
    platforms: [.iOS(.v16), .macOS(.v13), .watchOS(.v9)],
    products: [.library(name: "StrandTraining", targets: ["StrandTraining"])],
    targets: [
        .target(
            name: "StrandTraining",
            // The shipped offline exercise catalogue (MIT data, no media — see BundledExerciseCatalog).
            resources: [.process("Resources")],
            swiftSettings: [.unsafeFlags(["-O"])]),
        .testTarget(name: "StrandTrainingTests", dependencies: ["StrandTraining"], exclude: ["Personas/golden", "Personas/old-plans"]),
    ]
)
