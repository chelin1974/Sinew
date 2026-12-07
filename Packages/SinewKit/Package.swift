// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SinewKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .watchOS(.v10),
    ],
    products: [
        .library(name: "SinewKit", targets: ["SinewKit"]),
    ],
    targets: [
        .target(
            name: "SinewKit",
            resources: [.process("Resources")]
        ),
        .testTarget(name: "SinewKitTests", dependencies: ["SinewKit"]),
    ]
)
