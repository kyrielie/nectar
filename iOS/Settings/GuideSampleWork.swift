//
//  GuideSampleWork.swift
//  NetNewsWire-iOS
//
//  Creates and cleans up a temporary 2-chapter sample work for the interactive
//  Guide tour so every screen (Shelves, Timeline, Reader, Table of Contents)
//  has live content even on an empty library, without touching real works.
//

import Foundation
import Account
import Articles
import RSParser

@MainActor enum GuideSampleWork {

	static let shelfURL = "nectar-guide://sample-shelf"
	static let shelfName = "Nectar Tour"
	static let uniqueID = "nectar-guide-sample-work"

	static func isSampleArticle(_ article: Article) -> Bool {
		article.uniqueID == uniqueID || article.feedID == shelfURL
	}

	/// Creates (or refreshes) the temporary sample shelf and 2-chapter work in `account`.
	static func createSampleWork(in account: Account) async -> (feed: Feed, article: Article)? {
		let feed: Feed
		if let existing = account.existingFeed(withURL: shelfURL) {
			feed = existing
		} else {
			let created: Feed? = await withCheckedContinuation { continuation in
				account.createFeed(url: shelfURL, name: shelfName, container: account, validateFeed: false) { result in
					switch result {
					case .success(let newFeed):
						continuation.resume(returning: newFeed)
					case .failure:
						continuation.resume(returning: account.existingFeed(withURL: shelfURL))
					}
				}
			}
			guard let created else { return nil }
			feed = created
		}

		let now = Date()
		let author = ParsedAuthor(name: "Nectar", url: nil, avatarURL: nil, emailAddress: nil)
		let parsedItem = ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: shelfURL,
			url: "https://nectar.reader/guide/sample-work",
			externalURL: nil,
			title: GuideContent.sampleWorkTitle,
			language: "en",
			contentHTML: GuideContent.sampleWorkHTML,
			contentText: nil,
			markdown: nil,
			summary: GuideContent.sampleWorkSummaryHTML,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: Set([author]),
			tags: Set(["Guide", "Sample"]),
			attachments: nil,
			isAmbrosiaItem: false,
			wordCount: 180,
			chapterCurrent: 2,
			chapterTotal: 2,
			isComplete: true,
			fandoms: ["Nectar Tour"],
			relationships: nil,
			characters: nil,
			ratings: ["General Audiences"],
			warnings: ["No Archive Warnings Apply"],
			categories: nil,
			additionalTags: ["Offline Reading", "Themes & Typography", "Highlights & Notes"],
			series: nil,
			commentCount: nil,
			kudosCount: nil,
			bookmarkCount: nil,
			hitCount: nil,
			isRestricted: false,
			ao3Language: "English",
			collections: nil,
			dateBookmarked: nil,
			lastPrefaceFetchDate: nil,
			ao3WorkID: nil
		)

		_ = await account.updateAsync(feedID: feed.feedID, parsedItems: Set([parsedItem]), deleteOlder: true)
		let fetched = await account.fetchArticlesAsync(.feed(feed))
		guard let article = fetched.first(where: { $0.uniqueID == uniqueID }) ?? fetched.first else {
			return nil
		}
		return (feed, article)
	}

	/// Deletes the temporary sample work, any annotations created on it, and its shelf.
	static func cleanupSampleWork(in account: Account) async {
		guard let feed = account.existingFeed(withURL: shelfURL) else {
			return
		}
		let articles = await account.fetchArticlesAsync(.feed(feed))
		for article in articles {
			if !article.bookKey.isEmpty {
				let annotations = await account.annotations.fetchAnnotations(forBookKey: article.bookKey)
				for annotation in annotations {
					await account.annotations.deleteAnnotation(annotationID: annotation.annotationID)
				}
			}
		}
		let articleIDs = Set(articles.map(\.articleID))
		if !articleIDs.isEmpty {
			await account.delete(articleIDs: articleIDs)
		}
		account.removeFeedFromTreeAtTopLevel(feed)
	}

	/// Crash-safe sweep across all active accounts (called on app launch and tour teardown).
	static func cleanupAllAccounts() async {
		for account in AccountManager.shared.activeAccounts {
			await cleanupSampleWork(in: account)
		}
	}
}
