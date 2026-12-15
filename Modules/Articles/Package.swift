// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "Articles",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "Articles",
			targets: ["Articles"])
	],
	dependencies: [
		.package(path: "../RSCore")
	],
	targets: [
		.target(
			name: "Articles",
			dependencies: [
				"RSCore"
			],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances")
			]),
		.testTarget(
			name: "ArticlesTests",
			dependencies: ["Articles"],
			swiftSettings: [.swiftLanguageMode(.v6)])
	]
)
