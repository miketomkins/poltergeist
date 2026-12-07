// swift-tools-version:6.0
import PackageDescription

// The only module that imports Citadel (SSH), the same way the VNC engine is confined to
// App/Session. Citadel and swift-nio-ssh are exact; these are the revisions reviewed in #49:
//   Citadel 0.12.1          ae8562f895de06ccb86fdb1cbb65fd99c8976e12
//   swift-nio-ssh 0.3.8     053c2aaa300c8c5bca0f3ed39b2eacfa6de07615 (Wellz26 fork, Citadel's pick)
let package = Package(
    name: "PoltergeistSSH",
    platforms: [
        .iOS(.v17),
        .macOS(.v15)
    ],
    products: [
        .library(name: "PoltergeistSSH", targets: ["PoltergeistSSH"])
    ],
    dependencies: [
        .package(path: "../PoltergeistCore"),
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1"),
        .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", exact: "0.3.8"),
    ],
    targets: [
        .target(
            name: "PoltergeistSSH",
            dependencies: [
                "PoltergeistCore",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
            ]
        ),
        .testTarget(
            name: "PoltergeistSSHTests",
            dependencies: ["PoltergeistSSH"]
        )
    ],
    swiftLanguageModes: [.v5]
)
