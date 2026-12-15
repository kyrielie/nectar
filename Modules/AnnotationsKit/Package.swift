// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "AnnotationsKit",
	platforms: [.iOS(.v16)],
	products: [
		.library(name: "AnnotationsKit", targets: ["AnnotationsKit"])
	],
	dependencies: [
		.package(path: "../Articles")
	],
	targets: [
		.target(name: "AnnotationsKit", dependencies: ["Articles"], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault"), .enableUpcomingFeature("InferIsolatedConformances")]),
		.testTarget(name: "AnnotationsKitTests", dependencies: ["AnnotationsKit"], swiftSettings: [.swiftLanguageMode(.v6)])
	]
)
