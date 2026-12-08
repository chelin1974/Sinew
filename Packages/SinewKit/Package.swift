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
        .library(name: "SinewAPI", targets: ["SinewAPI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.14.4"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.13.4"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", from: "1.4.0"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "SinewKit",
            resources: [.process("Resources")]
        ),
        // The client for the Sinew API, generated from contract/openapi.yaml.
        .target(
            name: "SinewAPI",
            dependencies: [
                "SinewKit",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            plugins: [.plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator")]
        ),
        .testTarget(name: "SinewKitTests", dependencies: ["SinewKit"]),
        .testTarget(
            name: "SinewAPITests",
            dependencies: [
                "SinewAPI",
                "SinewKit",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),
    ]
)
