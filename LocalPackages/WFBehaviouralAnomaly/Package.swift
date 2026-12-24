// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WFBehaviouralAnomaly",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "WFBehaviouralAnomaly", targets: ["WFBehaviouralAnomaly"])
    ],
    targets: [
        .target(
            name: "WFBehaviouralAnomaly",
            resources: [.copy("Resources/chronos-3-mini.mlpackage")]
        ),
        .testTarget(name: "WFBehaviouralAnomalyTests", dependencies: ["WFBehaviouralAnomaly"], resources: [.process("Fixtures")])
    ]
)
