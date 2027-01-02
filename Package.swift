// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Offshoot",
    platforms: [.macOS(.v14), .iOS("26.0")],
    products: [.library(name: "OffshootPhone", targets: ["OffshootPhone"]), .library(name: "OffshootCore", targets: ["OffshootCore"])],
    targets: [
        .target(name: "OffshootCore"),
        .target(name: "OffshootStyle", dependencies: ["OffshootCore"]),
        .target(name: "OffshootUI", dependencies: ["OffshootCore", "OffshootStyle"]),
        .target(name: "OffshootPhone", dependencies: ["OffshootCore", "OffshootStyle"]),
        .executableTarget(name: "Offshoot", dependencies: ["OffshootUI", "OffshootStyle"]),
        .executableTarget(name: "OffshootCheck", dependencies: ["OffshootUI", "OffshootCore", "OffshootStyle"]),
        .testTarget(name: "OffshootCoreTests", dependencies: ["OffshootCore"]),
    ],
    swiftLanguageModes: [.v5]
)
