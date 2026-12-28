//
//  GuideSampleWorkTests.swift
//  NetNewsWire-iOSTests
//
//  Verifies temporary Guide tour sample work creation, side-effect isolation,
//  and complete cleanup (including annotations and temporary shelf removal).
//

import Foundation
import Testing
@testable import Account
import AnnotationsKit
import Articles
@testable import Nectar

@MainActor @Suite struct GuideSampleWorkTests {

	@Test("GuideContent pages have unique IDs and non-empty copy")
	func guideContentPagesAreWellFormed() {
		#expect(!GuideContent.pages.isEmpty)
		let ids = Set(GuideContent.pages.map(\.id))
		#expect(ids.count == GuideContent.pages.count)
		for page in GuideContent.pages {
			#expect(!page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
			#expect(!page.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
		}
	}

	@Test("GuideSampleWork creates a 2-chapter sample work and cleans it up completely without touching real shelves")
	func sampleWorkCreationAndCleanup() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GuideSampleWork-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }

		let account = Account(dataFolder: folder.path, type: .onMyMac, accountID: "guide-test-\(UUID().uuidString)")

		// Create a real user shelf to ensure cleanup never touches it.
		let realShelfURL = Account.makeManualImportShelfURL()
		let realShelf = account.createFeed(with: "Real Shelf", url: realShelfURL, feedID: realShelfURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(realShelf)

		let sample = try #require(await GuideSampleWork.createSampleWork(in: account))
		#expect(sample.feed.url == GuideSampleWork.shelfURL)
		#expect(GuideSampleWork.isSampleArticle(sample.article))
		#expect(sample.article.chapterCurrent == 2)
		#expect(sample.article.chapterTotal == 2)
		#expect(account.existingFeed(withURL: GuideSampleWork.shelfURL) != nil)

		// Add an annotation to the sample work to verify cleanup deletes it too.
		let annotation = Annotation(
			annotationID: "guide-anno-1",
			articleID: sample.article.articleID,
			bookKey: sample.article.bookKey,
			quoteExact: "Welcome to Nectar",
			quotePrefix: "",
			quoteSuffix: "",
			rootSelector: "#workskin",
			startOffset: 0,
			endOffset: 17,
			color: .yellow,
			note: "Tour note",
			chapterTitle: "Chapter 1: Getting Settled",
			createdAt: Date(),
			updatedAt: Date()
		)
		await account.annotations.saveAnnotation(annotation)
		#expect(!(await account.annotations.fetchAnnotations(forBookKey: sample.article.bookKey)).isEmpty)

		await GuideSampleWork.cleanupSampleWork(in: account)

		#expect(account.existingFeed(withURL: GuideSampleWork.shelfURL) == nil)
		let remainingArticles = await account.fetchArticlesAsync(.articleIDs([sample.article.articleID]))
		#expect(remainingArticles.isEmpty)
		let remainingAnnotations = await account.annotations.fetchAnnotations(forBookKey: sample.article.bookKey)
		#expect(remainingAnnotations.isEmpty)
		#expect(account.existingFeed(withURL: realShelfURL) != nil)
	}
}
