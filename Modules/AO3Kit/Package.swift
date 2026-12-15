// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "AO3Kit",
	platforms: [.iOS(.v16)],
	products: [
		.library(name: "AO3Kit", targets: ["AO3Kit"])
	],
	dependencies: [
		.package(path: "../RSParser"),
		.package(path: "../RSWeb"),
		.package(path: "../RSCore"),
		.package(path: "../ActivityLog"),
		.package(path: "../Articles"),
		.package(path: "../ErrorLog")
	],
	targets: [
		.target(
			name: "AO3Kit",
			dependencies: ["RSParser", "RSWeb", "RSCore", "ActivityLog", "Articles", "ErrorLog"],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances")
			]),
		.testTarget(
			name: "AO3KitTests",
			dependencies: ["AO3Kit", "Articles", "RSParser", "RSWeb"],
			resources: [.copy("Resources")],
			swiftSettings: [.swiftLanguageMode(.v6)])
	]
)
