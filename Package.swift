// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "InkNote",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "InkNoteCore",
            path: "Sources/InkNoteCore"
        ),
        .executableTarget(
            name: "InkNote",
            dependencies: ["InkNoteCore"],
            path: "Sources/InkNote"
        ),
        .testTarget(
            name: "InkNoteCoreTests",
            dependencies: ["InkNoteCore"],
            path: "Tests/InkNoteCoreTests"
        ),
    ]
)
