// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "Images",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "Images",
			targets: ["Images"])
	],
	dependencies: [
		.package(path: "../RSCore"),
		.package(path: "../RSDatabase"),
		.package(path: "../RSWeb"),
		.package(path: "../Account"),
		.package(path: "../Articles"),
		.package(path: "../HTMLMetadata"),
		.package(path: "../ActivityLog")
	],
	targets: [
		.target(
			name: "Images",
			dependencies: [
				"RSCore",
				"RSDatabase",
				"RSWeb",
				"Account",
				"Articles",
				"HTMLMetadata",
				"ActivityLog"
			],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances"),
				.unsafeFlags(["-warnings-as-errors"])
			]
		),
		.testTarget(
			name: "ImagesTests",
			dependencies: ["Images"],
			swiftSettings: [.swiftLanguageMode(.v6)]
		)
	]
)
