// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "ArticlesDatabase",
	platforms: [.iOS(.v16)],
	products: [
		.library(
			name: "ArticlesDatabase",
			targets: ["ArticlesDatabase"])
	],
	dependencies: [
		.package(path: "../Articles"),
		.package(path: "../RSCore"),
		.package(path: "../RSParser"),
		.package(path: "../RSDatabase"),
		.package(path: "../ErrorLog")
	],
	targets: [
		.target(
			name: "ArticlesDatabase",
			dependencies: [
				"RSCore",
				"RSDatabase",
				"RSParser",
				"Articles",
				"ErrorLog"
			],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances")
			]
		),
		.testTarget(
			name: "ArticlesDatabaseTests",
			dependencies: [
				"ArticlesDatabase",
				"RSParser",
				"Articles"
			],
			swiftSettings: [
				.swiftLanguageMode(.v6),
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances")
			]
		)
	]
)
