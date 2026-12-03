// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "PoltergeistCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "PoltergeistCore", targets: ["PoltergeistCore"])
    ],
    targets: [
        .target(name: "PoltergeistCore"),
        .testTarget(
            name: "PoltergeistCoreTests",
            dependencies: ["PoltergeistCore"]
        )
    ]
)
