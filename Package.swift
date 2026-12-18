// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipPaw",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ClipPaw",
            path: "Sources/ClipPaw",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Security"),
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "ClipPawTests",
            dependencies: ["ClipPaw"],
            path: "Tests/ClipPawTests"
        ),
    ]
)
