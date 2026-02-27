// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SQCMoya",
    platforms: [
        .iOS(.v15),
        .macOS(.v12)
    ],
    products: [
        .library(name: "SQCMoya", targets: ["SQCMoya"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sunqichaoPHP/SQCAlamofire.git", from: "1.0.0"),
    ],
    targets: [
        .target(name: "SQCMoya", dependencies: ["SQCAlamofire"], path: "Sources/SQCMoya"),
    ]
)
