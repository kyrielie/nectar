//
//  HTMLMetadataTests.swift
//  HTMLMetadataTests
//

import Testing
import Foundation
import RSParser
@testable import HTMLMetadata

@Suite("HTMLMetadata")
@MainActor
struct HTMLMetadataTests {

	private static func makeTempDatabase() -> HTMLMetadataDatabase {
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HTMLMetadataTests-\(UUID().uuidString)")
		try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		let path = tempDir.appendingPathComponent("htmlmetadata.sqlite3").path
		return HTMLMetadataDatabase(databasePath: path)
	}

	@Test("noteFailure preserves existing record for staleCachedRecord and marks recentlyFailed")
	func noteFailureAndRecentlyFailed() async {
		let db = Self.makeTempDatabase()
		let url = "https://example.com/post"
		let record = HTMLMetadataRecord(url: url, favicons: [], appleTouchIcons: [], feedLinks: [], openGraphImages: [], twitterImageURL: nil)

		await db.save(record, statusCode: 200)
		#expect(await db.staleCachedRecord(for: url) != nil)
		#expect(!(await db.recentlyFailed(for: url)))

		await db.noteFailure(url: url, statusCode: 404)
		#expect(await db.recentlyFailed(for: url))
		#expect(await db.staleCachedRecord(for: url) != nil)
	}

	@Test("emptyCache clears in-memory cache while preserving SQLite persistence")
	func emptyCachePreservesDiskRecord() async {
		let db = Self.makeTempDatabase()
		let url = "https://example.com/cached"
		let record = HTMLMetadataRecord(url: url, favicons: [], appleTouchIcons: [], feedLinks: [], openGraphImages: [], twitterImageURL: nil)

		await db.save(record, statusCode: 200)
		await db.emptyCache()

		let reloaded = await db.staleCachedRecord(for: url)
		#expect(reloaded?.url == url)
	}
}
