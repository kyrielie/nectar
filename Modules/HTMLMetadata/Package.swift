// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "HTMLMetadata",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "HTMLMetadata",
			targets: ["HTMLMetadata"])
	],
	dependencies: [
		.package(path: "../RSCore"),
		.package(path: "../RSDatabase"),
		.package(path: "../RSParser"),
		.package(path: "../RSWeb"),
		.package(path: "../ActivityLog")
	],
	targets: [
		.target(
			name: "HTMLMetadata",
			dependencies: [
				"RSCore",
				"RSDatabase",
				"RSParser",
				"RSWeb",
				"ActivityLog"
			],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances"),
				.unsafeFlags(["-warnings-as-errors"])
			]
		),
		.testTarget(
			name: "HTMLMetadataTests",
			dependencies: ["HTMLMetadata"],
			swiftSettings: [.swiftLanguageMode(.v6)]
		)
	]
)
