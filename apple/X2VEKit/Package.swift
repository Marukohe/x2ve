// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "X2VEKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "X2VEKit", targets: ["X2VEKit"])],
    dependencies: [.package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.7.0")],
    targets: [
        .target(name: "X2VEKit", dependencies: ["SwiftSoup"]),
        .testTarget(name: "X2VEKitTests", dependencies: ["X2VEKit"])
    ]
)
