//
//  ImagesTests.swift
//  ImagesTests
//

import Testing
import Foundation
import UIKit
import RSCore
@testable import Images

@Suite("Images")
@MainActor
struct ImagesTests {

	@Test("IconImage luminance detects bright vs dark solid images")
	func iconImageLuminance() {
		let size = CGSize(width: 10, height: 10)
		let blackImage = UIGraphicsImageRenderer(size: size).image { ctx in
			UIColor.black.setFill()
			ctx.fill(CGRect(origin: .zero, size: size))
		}
		let whiteImage = UIGraphicsImageRenderer(size: size).image { ctx in
			UIColor.white.setFill()
			ctx.fill(CGRect(origin: .zero, size: size))
		}

		let darkIcon = IconImage(RSImage(cgImage: blackImage.cgImage!))
		let brightIcon = IconImage(RSImage(cgImage: whiteImage.cgImage!))

		#expect(darkIcon.isDark)
		#expect(brightIcon.isBright)
	}

	@Test("ColorHash produces deterministic hash for identical inputs")
	func colorHashDeterministic() {
		let a = ColorHash("https://example.com/feed")
		let b = ColorHash("https://example.com/feed")
		let c = ColorHash("https://example.com/other")

		#expect(a.bkdrHash == b.bkdrHash)
		#expect(a.bkdrHash != c.bkdrHash)
	}

	@Test("ImageMetadataDatabase records and clears failures")
	func imageMetadataFailureTracking() {
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ImagesTests-\(UUID().uuidString)")
		try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		let db = ImageMetadataDatabase(databasePath: tempDir.appendingPathComponent("images.sqlite3").path)
		let url = "https://example.com/favicon.ico"

		#expect(!db.recentlyFailed(url: url))
		db.recordFailure(url: url, statusCode: 404)
		#expect(db.recentlyFailed(url: url))
		db.clearFailure(url: url)
		#expect(!db.recentlyFailed(url: url))
	}

	@Test("FeedIconRequest is Hashable and decouples cached icon lookup from Account")
	func feedIconRequestDecoupledLookup() {
		let requestA = FeedIconRequest(
			feedID: "feed-1",
			url: "https://example.com/feed.xml",
			homePageURL: "https://example.com",
			faviconURL: "https://example.com/favicon.ico",
			nameForDisplay: "Example"
		)
		let requestB = FeedIconRequest(
			feedID: "feed-1",
			url: "https://example.com/feed.xml",
			homePageURL: "https://example.com",
			faviconURL: "https://example.com/favicon.ico",
			nameForDisplay: "Example"
		)
		#expect(requestA == requestB)
		#expect(FaviconDownloader.shared.cachedFaviconURL(for: requestA) == "https://example.com/favicon.ico")
		#expect(FeedIconDownloader.shared.cachedIcon(for: requestA) == nil)
	}

	@Test("scaleImageData scales oversized PNG off the main actor")
	func scaleImageDataDownscalesOversizedImage() async throws {
		let size = CGSize(width: 256, height: 256)
		let renderer = UIGraphicsImageRenderer(size: size)
		let pngData = renderer.pngData { ctx in
			UIColor.systemBlue.setFill()
			ctx.fill(CGRect(origin: .zero, size: size))
		}

		let scaledData = try #require(await ImageDownloader.scaleImageData(pngData, maxPixelSize: 64))
		let scaledImage = UIImage(data: scaledData)
		#expect(scaledImage != nil)
		if let cgImage = scaledImage?.cgImage {
			#expect(max(cgImage.width, cgImage.height) <= 64)
		}
	}
}
