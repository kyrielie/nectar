// swift-tools-version:6.2
import PackageDescription

let package = Package(name: "AppChrome", platforms: [.iOS(.v16)], products: [.library(name: "AppChrome", targets: ["AppChrome"])], dependencies: [.package(path: "../Articles"), .package(path: "../HexColor")], targets: [
	.target(name: "AppChrome", dependencies: ["Articles"], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault"), .enableUpcomingFeature("InferIsolatedConformances")]),
	.testTarget(name: "AppChromeTests", dependencies: ["AppChrome", "Articles", "HexColor"], swiftSettings: [.swiftLanguageMode(.v6)])
])
