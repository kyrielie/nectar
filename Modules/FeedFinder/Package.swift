// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "FeedFinder",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "FeedFinder",
			targets: ["FeedFinder"])
	],
	dependencies: [
		.package(path: "../RSWeb"),
		.package(path: "../RSParser"),
		.package(path: "../RSCore"),
		.package(path: "../ActivityLog")
	],
	targets: [
		.target(
			name: "FeedFinder",
			dependencies: [
				"RSWeb",
				"RSParser",
				"RSCore",
				"ActivityLog"
			],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances"),
				.unsafeFlags(["-warnings-as-errors"])
			]
		),
		.testTarget(
			name: "FeedFinderTests",
			dependencies: ["FeedFinder"],
			swiftSettings: [.swiftLanguageMode(.v6)])
	]
)
