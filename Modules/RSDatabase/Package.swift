// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "RSDatabase",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "RSDatabase",
			targets: ["RSDatabase"]),
		.library(
			name: "RSDatabaseObjC",
			targets: ["RSDatabaseObjC"])
	],
	dependencies: [
	],
	targets: [
		.target(
			name: "RSDatabase",
			dependencies: ["RSDatabaseObjC"],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances")
			]
		),
		.target(
			name: "RSDatabaseObjC",
			dependencies: []
		),
		.testTarget(
			name: "RSDatabaseTests",
			dependencies: ["RSDatabase", "RSDatabaseObjC"],
			swiftSettings: [.swiftLanguageMode(.v6)])
	]
)
