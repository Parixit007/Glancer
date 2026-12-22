// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Glancer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Glancer", targets: ["Glancer"]),
    ],
    targets: [
        // Pure logic: geometry, shapes, placement, snap rendering. No windows, no camera.
        .target(name: "GlancerCore"),
        // The menu bar app.
        .executableTarget(name: "Glancer", dependencies: ["GlancerCore"]),
        .testTarget(name: "GlancerCoreTests", dependencies: ["GlancerCore"]),
        // Opens real windows with a drawing instead of the camera.
        .testTarget(name: "GlancerTests", dependencies: ["Glancer", "GlancerCore"]),
    ]
)
