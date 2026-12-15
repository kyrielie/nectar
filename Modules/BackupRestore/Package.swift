// swift-tools-version:6.2
import PackageDescription

let package = Package(name: "BackupRestore", platforms: [.iOS(.v16)], products: [.library(name: "BackupRestore", targets: ["BackupRestore"])], dependencies: [
	.package(path: "../Account"), .package(path: "../ArticleTheming"), .package(path: "../ErrorLog"), .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.20")
], targets: [
	.target(name: "BackupRestore", dependencies: ["Account", "ArticleTheming", "ErrorLog", "ZIPFoundation"], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault"), .enableUpcomingFeature("InferIsolatedConformances")]),
	.testTarget(name: "BackupRestoreTests", dependencies: ["BackupRestore", "Account", "ZIPFoundation"], swiftSettings: [.swiftLanguageMode(.v6)])
])
