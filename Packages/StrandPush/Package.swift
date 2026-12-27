// swift-tools-version: 5.9
import PackageDescription

// The self-hosted push (#1314, `docs/PUSH_PROTOCOL.md`) and the agent inbox (`docs/AGENT_BRIDGE.md`), shared by
// iOS and Android (fork decision 2026-12-16, agent bridge plan). Everything that decides what leaves the phone
// lives here: the stream registry, the NDJSON encoding, cursors and day hashes, acknowledgement checks, the
// endpoint policy, the failure taxonomy and the food-block inbox. The hosts keep only the platform parts: the HTTP
// request itself, background scheduling, the token in the keychain or keystore, and the settings screen.
// Its own package rather than a folder of StrandCore: it needs only WhoopStore and SHA-256, its tests build in
// seconds, and the one network-facing part of the core stays a small, separately reviewable unit.
let package = Package(
    name: "StrandPush",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "StrandPush", targets: ["StrandPush"])],
    dependencies: [
        .package(path: "../WhoopStore"),
        // Pinned EXACT, the same versions as every other package and project.yml, so SPM resolves one copy.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "6.29.3"),
        // CryptoKit on Apple, the same SHA-256 API backed by BoringSSL on Android/Linux.
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.2"),
    ],
    targets: [
        .target(
            name: "StrandPush",
            dependencies: ["WhoopStore",
                           .product(name: "GRDB", package: "GRDB.swift"),
                           .product(name: "Crypto", package: "swift-crypto")]),
        .testTarget(
            name: "StrandPushTests",
            dependencies: ["StrandPush", "WhoopStore", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Fixtures")]),
    ]
)
