// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SelectionExplain",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "SelectionExplain",
            path: "Sources/SelectionExplain"
        )
    ]
)
