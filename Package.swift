// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SyncSpeaker",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/hummingbird-project/hummingbird-websocket.git", from: "2.0.0"),
    ],
    targets: [
        // Real-time-safe C kernels: playout renderer, capture FIFO.
        .target(name: "CDSP"),
        // The Mac app. The iPhone app also compiles Protocol/ (see Apps/Phone/project.yml).
        .executableTarget(
            name: "SyncSpeaker",
            dependencies: [
                "CDSP",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HummingbirdWebSocket", package: "hummingbird-websocket"),
            ]
        ),
        .testTarget(name: "SyncSpeakerTests", dependencies: ["SyncSpeaker", "CDSP"]),
    ]
)
