// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "InkNote",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "InkNote",
            path: "Sources/InkNote"
        )
    ]
)
