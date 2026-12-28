//
//  AccountScopedDomainsCharacterizationTests.swift
//  AccountTests
//
//  Characterization tests locking down Account-level CRUD and notification
//  side effects for the four Nectar-owned secondary domains (WorkRevisions,
//  ActivityHistory, Annotations, TagRules) before scoped store extraction.
//

import Foundation
import Testing
import Articles
import ArticlesDatabase
import AO3Kit
import RSParser
@testable import Account

@Suite("Account Scoped Domains Characterization", .serialized)
@MainActor
struct AccountScopedDomainsCharacterizationTests {

	private func seedWork(in account: Account, uniqueID: String, contentHTML: String = "<div id=\"workskin\">v1</div>") async -> String {
		let feedURL = "https://archiveofourown.org/tags/test-\(uniqueID)/feed.atom"
		let feed = account.createFeed(with: "Test Feed", url: feedURL, feedID: feedURL, homePageURL: nil)
		account.addFeedIfNotInAnyFolder(feed)

		let item = ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: feedURL,
			url: "https://archiveofourown.org/works/\(uniqueID)",
			externalURL: nil,
			title: "Work \(uniqueID)",
			language: nil,
			contentHTML: contentHTML,
			contentText: nil,
			markdown: nil,
			summary: nil,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			tags: nil,
			attachments: nil,
			ao3WorkID: uniqueID
		)
		_ = await account.updateAsync(feedID: feed.feedID, parsedItems: [item], deleteOlder: false)
		return WorkIdentity.workID(feedID: feed.feedID, uniqueID: uniqueID, ao3WorkID: uniqueID)
	}

	@Test("Account annotations CRUD round-trips and posts AnnotationsDidChange")
	func annotationsRoundTripAndNotification() async {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		let articleID = await seedWork(in: account, uniqueID: "annot-char-1")
		var notificationCount = 0
		let observer = NotificationCenter.default.addObserver(
			forName: .AnnotationsDidChange,
			object: account,
			queue: .main
		) { _ in
			MainActor.assumeIsolated {
				notificationCount += 1
			}
		}
		defer { NotificationCenter.default.removeObserver(observer) }

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		let annotation = Annotation(
			annotationID: "annot-1",
			articleID: articleID,
			bookKey: nil,
			quoteExact: "highlighted text",
			quotePrefix: "before ",
			quoteSuffix: " after",
			startOffset: 0,
			endOffset: 16,
			color: .yellow,
			note: "initial note",
			chapterTitle: "Chapter 1",
			createdAt: now,
			updatedAt: now
		)

		await account.annotations.saveAnnotation(annotation)
		let fetchedAfterSave = await account.annotations.fetchAnnotations(forArticleID: articleID)
		#expect(fetchedAfterSave.count == 1)
		#expect(fetchedAfterSave.first?.note == "initial note")

		await account.annotations.updateAnnotationNote(annotationID: "annot-1", note: "updated note")
		await account.annotations.updateAnnotationColor(annotationID: "annot-1", color: .blue)
		let fetchedAfterUpdate = await account.annotations.fetchAllAnnotations()
		#expect(fetchedAfterUpdate.first?.note == "updated note")
		#expect(fetchedAfterUpdate.first?.color == .blue)

		await account.annotations.deleteAnnotation(annotationID: "annot-1")
		let fetchedAfterDelete = await account.annotations.fetchAnnotations(forArticleID: articleID)
		#expect(fetchedAfterDelete.isEmpty)
		#expect(notificationCount == 4)
	}

	@Test("Account tag ignore and allowlist rules round-trip and post TagIgnoreRulesDidChange")
	func tagRulesRoundTripAndNotification() async {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		var notificationCount = 0
		let observer = NotificationCenter.default.addObserver(
			forName: .TagIgnoreRulesDidChange,
			object: account,
			queue: .main
		) { _ in
			MainActor.assumeIsolated {
				notificationCount += 1
			}
		}
		defer { NotificationCenter.default.removeObserver(observer) }

		let ignoreRule = await account.tagRules.addTagIgnoreRuleAsync(kind: .freeform, value: "Angst", label: "Angst")
		#expect(ignoreRule != nil)
		let ignoreRules = await account.tagRules.fetchTagIgnoreRulesAsync()
		#expect(ignoreRules.count == 1)

		let allowRule = await account.tagRules.addTagAllowlistRuleAsync(kind: .fandom, value: "Cozy Fandom", label: "Cozy Fandom")
		#expect(allowRule != nil)
		let allowRules = await account.tagRules.fetchTagAllowlistRulesAsync()
		#expect(allowRules.count == 1)

		if let ruleID = ignoreRule?.ruleID {
			await account.tagRules.removeTagIgnoreRuleAsync(ruleID: ruleID)
		}
		await account.tagRules.clearAllTagAllowlistRulesAsync()

		#expect((await account.tagRules.fetchTagIgnoreRulesAsync()).isEmpty)
		#expect((await account.tagRules.fetchTagAllowlistRulesAsync()).isEmpty)

		try? await Task.sleep(for: .milliseconds(30))
		#expect(notificationCount >= 4)
	}

	@Test("Account activity history insert, search prune, and clear round-trip")
	func activityHistoryRoundTrip() async {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		let statusEvent = ActivityEvent(
			kind: .statusChange,
			workID: "work-1",
			occurredAt: now,
			payload: .statusChange(key: "starred", value: true, title: "Title", author: "Author")
		)
		let searchEvent = ActivityEvent(
			kind: .search,
			workID: nil,
			occurredAt: now.addingTimeInterval(10),
			payload: .search(query: "found family", filterSummary: nil, resultCount: 3)
		)

		account.activityHistory.insertActivityEvent(statusEvent)
		account.activityHistory.insertSearchEvent(searchEvent, keepingNewest: 50)

		let allEvents = await account.activityHistory.fetchActivityEventsAsync(limit: 20)
		#expect(allEvents.count == 2)

		let searchesOnly = await account.activityHistory.fetchActivityEventsAsync(kind: .search, limit: 20)
		#expect(searchesOnly.count == 1)

		account.activityHistory.clearSearchHistory()
		let remainingAfterSearchClear = await account.activityHistory.fetchActivityEventsAsync(limit: 20)
		#expect(remainingAfterSearchClear.count == 1)
		#expect(remainingAfterSearchClear.first?.kind == .statusChange)

		account.activityHistory.clearAllActivityEvents()
		let afterClearAll = await account.activityHistory.fetchActivityEventsAsync(limit: 20)
		#expect(afterClearAll.isEmpty)
	}

	@Test("Account switchActiveRevision posts ao3ChapterFetchDidComplete with articleID")
	func workRevisionsSwitchPostsNotification() async {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		let articleID = await seedWork(in: account, uniqueID: "rev-char-1", contentHTML: "<div id=\"workskin\">v1</div>")
		let t1 = Date(timeIntervalSince1970: 1_000)
		await account.workRevisions.recordWorkCheckTimestamps(
			forArticleID: articleID,
			contentCheckedAt: t1,
			contentFetchedAt: t1,
			contentChangedAt: t1,
			activeContentHash: "hash-v1",
			activeContentSource: "ao3"
		)
		await account.workRevisions.saveWorkRevision(
			forArticleID: articleID,
			source: "ambrosia",
			status: "archived",
			contentHash: "hash-v2",
			firstSeenAt: t1,
			lastSeenAt: t1,
			wordCount: 200,
			chapterCount: 1,
			isProtected: true,
			changeSummary: "Archived copy",
			chapterHashesJSON: nil,
			contentHTML: "<div id=\"workskin\">v2</div>"
		)

		let revisions = await account.workRevisions.fetchWorkRevisionsAsync(forArticleID: articleID)
		#expect(revisions.count == 1)

		var notifiedArticleID: String?
		let observer = NotificationCenter.default.addObserver(
			forName: .ao3ChapterFetchDidComplete,
			object: nil,
			queue: .main
		) { note in
			let captured = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String
			MainActor.assumeIsolated {
				notifiedArticleID = captured
			}
		}
		defer { NotificationCenter.default.removeObserver(observer) }

		let switched = await account.workRevisions.switchActiveRevision(
			forArticleID: articleID,
			revisionID: revisions[0].revisionID,
			markAsUserSelected: true
		)
		#expect(switched == true)

		try? await Task.sleep(for: .milliseconds(30))
		#expect(notifiedArticleID == articleID)
	}
}
