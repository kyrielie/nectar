// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "RSTree",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "RSTree",
			targets: ["RSTree"])
	],
	targets: [
		.target(
			name: "RSTree",
			dependencies: [],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances")
			]),
		.testTarget(
			name: "RSTreeTests",
			dependencies: ["RSTree"],
			swiftSettings: [.swiftLanguageMode(.v6)]
		)
	]
)
