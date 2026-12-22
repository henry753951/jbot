// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "JBotKit",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "JBotContracts", targets: ["JBotContracts"]),
        .library(name: "JBotSync", targets: ["JBotSync"]),
        .library(name: "JBotSpatial", targets: ["JBotSpatial"]),
        .library(name: "JBotPerception", targets: ["JBotPerception"]),
        .library(name: "JBotDesign", targets: ["JBotDesign"]),
        .library(name: "JBotMap", targets: ["JBotMap"]),
        .library(name: "FeatureHome", targets: ["FeatureHome"]),
        .library(name: "FeatureSidebar", targets: ["FeatureSidebar"]),
        .library(name: "FeatureSettings", targets: ["FeatureSettings"]),
        .library(name: "FeatureCalibration", targets: ["FeatureCalibration"]),
        .library(name: "FeatureScan", targets: ["FeatureScan"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", from: "1.43.0"),
    ],
    targets: [
        .target(
            name: "JBotContracts",
            dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")],
        ),
        .target(
            name: "JBotSync",
            dependencies: ["JBotContracts", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
        ),
        .target(
            name: "JBotSpatial",
            dependencies: ["JBotContracts", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
        ),
        .target(name: "JBotPerception", dependencies: ["JBotSpatial", "JBotSync", "JBotContracts"]),
        .target(name: "JBotDesign"),
        .target(name: "JBotMap", dependencies: ["JBotDesign", "JBotSpatial", "JBotContracts"]),

        .target(
            name: "FeatureHome",
            dependencies: ["JBotDesign", "JBotMap", "JBotSync", "JBotSpatial", "JBotPerception", "JBotContracts"],
        ),
        .target(
            name: "FeatureSidebar",
            dependencies: ["JBotDesign", "JBotSync", "JBotSpatial", "JBotContracts"],
        ),
        .target(
            name: "FeatureSettings",
            dependencies: [
                "JBotDesign",
                "JBotSync",
                "JBotSpatial",
                "JBotPerception",
                "JBotContracts",
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
            ],
        ),
        .target(name: "FeatureCalibration", dependencies: ["JBotDesign", "JBotSync", "JBotContracts"]),
        .target(name: "FeatureScan", dependencies: ["JBotDesign", "JBotSpatial"]),

        .testTarget(
            name: "JBotSyncTests",
            dependencies: ["JBotSync", "JBotContracts", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
        ),
        .testTarget(
            name: "JBotSpatialTests",
            dependencies: ["JBotSpatial", "JBotContracts", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
        ),
        .testTarget(name: "JBotPerceptionTests", dependencies: ["JBotPerception", "JBotSpatial", "JBotContracts"]),
        .testTarget(name: "JBotMapTests", dependencies: ["JBotMap", "JBotSpatial", "JBotContracts"]),
    ],
)
