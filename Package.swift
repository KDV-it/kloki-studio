// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KLokiStudio",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "KLokiStudio",
            path: "Sources/KLokiStudio"
        )
    ]
)
