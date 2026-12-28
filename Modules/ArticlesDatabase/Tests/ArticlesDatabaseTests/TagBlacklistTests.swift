//
//  TagBlacklistTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Tag Blocklist & Visibility Filtering", .serialized)
@MainActor
struct TagBlocklistTests {

	private static let feedID = "https://archiveofourown.org/tags/test/feed.atom"
	private static let feedURL = "https://archiveofourown.org/tags/test/works"

	private func insertSampleArticle(
		into db: ArticlesDatabase,
		id: String,
		title: String,
		feedID: String = Self.feedID,
		fandoms: [String] = ["Fandom A"],
		additionalTags: [String] = ["Fluff"],
		language: String = "English",
		starred: Bool = false,
		loved: Bool = false,
		read: Bool = false
	) async -> Article? {
		let now = Date()
		let item = ParsedItem(
			syncServiceID: id,
			uniqueID: id,
			feedURL: Self.feedURL,
			url: "https://archiveofourown.org/works/\(id)",
			externalURL: nil,
			title: title,
			language: language,
			contentHTML: "<p>\(title) body</p>",
			contentText: "\(title) body",
			markdown: nil,
			summary: nil,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: [ParsedAuthor(name: "Author One", url: nil, avatarURL: nil, emailAddress: nil)],
			tags: Set(additionalTags),
			attachments: nil,
			wordCount: 1000,
			chapterCurrent: 1,
			chapterTotal: 1,
			isComplete: true,
			fandoms: fandoms,
			ao3Language: language,
			ao3WorkID: id
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: feedID, deleteOlder: false)
		let fetched = await db.fetchArticlesAsync(articleIDs: [id])
		guard let article = fetched.first else {
			return nil
		}
		if starred {
			_ = await db.markAsync(articleIDs: [id], statusKey: .starred, flag: true)
		}
		if loved {
			_ = await db.markAsync(articleIDs: [id], statusKey: .loved, flag: true)
		}
		if read {
			_ = await db.markAsync(articleIDs: [id], statusKey: .read, flag: true)
		}
		return article
	}

	@Test func tagNormalizerFoldsUnicodeCaseDiacriticsAndWhitespace() {
		#expect(TagNormalizer.normalize("  Café  \t au\nLait ") == "cafe au lait")
		#expect(TagNormalizer.normalize("ＡＢＣ") == "abc")
		#expect(TagNormalizer.normalize("Major Character Death") == "major character death")
		#expect(TagNormalizer.normalize("   ") == "")
	}

	@Test func leakGuardAcrossPublicFetchAndCountAPIs() async {
		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(
			into: db,
			id: "1001",
			title: "Visible Work",
			fandoms: ["Good Fandom"],
			additionalTags: ["Fluff"],
			language: "English",
			read: false
		)
		_ = await insertSampleArticle(
			into: db,
			id: "1002",
			title: "Hidden Work",
			fandoms: ["Bad Fandom"],
			additionalTags: ["Major Character Death"],
			language: "French",
			read: false
		)
		_ = await insertSampleArticle(
			into: db,
			id: "1003",
			title: "Hidden Read Work",
			fandoms: ["Bad Fandom"],
			additionalTags: ["Angst"],
			language: "German",
			read: true
		)

		let rule = await db.addTagIgnoreRuleAsync(kind: .freeform, value: "major character death")
		let fandomRule = await db.addTagIgnoreRuleAsync(kind: .fandom, value: "bad fandom")
		#expect(rule != nil)
		#expect(fandomRule != nil)

		let feedIDs: Set<String> = [Self.feedID]

		// User-facing fetches exclude hidden works
		let allVisible = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(allVisible.map(\.articleID) == ["1001"])

		let unread = await db.fetchUnreadArticlesAsync(feedIDs: feedIDs, limit: nil)
		#expect(unread.map(\.articleID) == ["1001"])

		let read = await db.fetchedReadArticlesAsync(feedIDs: feedIDs, limit: nil)
		#expect(read.isEmpty)

		let readCount = await db.fetchReadArticlesCountAsync(feedIDs: feedIDs)
		#expect(readCount == 0)

		let today = await db.fetchTodayArticlesAsync(feedIDs: feedIDs, limit: nil)
		#expect(today.map(\.articleID) == ["1001"])

		let counts = await db.fetchArticleCountsAsync(feedIDs: feedIDs)
		#expect(counts.totalCount == 1)
		#expect(counts.unreadCount == 1)

		let allUnread = await db.fetchAllUnreadCountsAsync()
		#expect(allUnread?[Self.feedID] == 1)

		let feedUnread = await db.fetchUnreadCountsAsync(feedIDs: feedIDs)
		#expect(feedUnread[Self.feedID] == 1)

		let todayUnread = await db.fetchUnreadCountForTodayAsync(feedIDs: feedIDs)
		#expect(todayUnread == 1)

		let searchState = LibrarySearchState(query: "Work")
		let searchMatches = await db.fetchArticleSearchMatchesAsync(for: searchState, feedIDs: feedIDs)
		#expect(searchMatches.map(\.article.articleID) == ["1001"])

		let visibleTags = await db.fetchTagSuggestionsAsync(category: .fandom, prefix: "", limit: 50, feedIDs: feedIDs, includeHidden: false)
		#expect(visibleTags.map(\.name) == ["Good Fandom"])

		let allTagsIncludingHidden = await db.fetchTagSuggestionsAsync(category: .fandom, prefix: "", limit: 50, feedIDs: feedIDs, includeHidden: true)
		#expect(Set(allTagsIncludingHidden.map(\.name)) == Set(["Good Fandom", "Bad Fandom"]))

		let languages = await db.fetchAvailableLanguagesAsync(feedIDs: feedIDs)
		#expect(languages == ["English"])

		// Internal ID-batch and bookKey lookups remain unfiltered
		let byIDs = await db.fetchArticlesAsync(articleIDs: ["1001", "1002", "1003"])
		#expect(byIDs.count == 3)

		let byBookKeys = await db.fetchArticlesAsync(bookKeys: ["ao3-work:1002"])
		#expect(byBookKeys.map(\.articleID) == ["1002"])

		// Removing rules restores visibility
		await db.clearAllTagIgnoreRulesAsync()
		let restored = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(restored.count == 3)
	}

	@Test func protectedWorksToggleControlsVisibility() async {
		let previous = ArticlesDatabase.keepProtectedWorksVisible
		defer { ArticlesDatabase.keepProtectedWorksVisible = previous }

		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(
			into: db,
			id: "2001",
			title: "Starred Hidden",
			fandoms: ["Blocked Fandom"],
			starred: true
		)
		_ = await insertSampleArticle(
			into: db,
			id: "2002",
			title: "Loved Hidden",
			fandoms: ["Blocked Fandom"],
			loved: true
		)
		let progressWork = await insertSampleArticle(
			into: db,
			id: "2003",
			title: "Progress Hidden",
			fandoms: ["Blocked Fandom"]
		)
		if let progressWork {
			_ = await db.saveReadingProgressAsync(0.4, articleID: progressWork.articleID)
		}
		_ = await insertSampleArticle(
			into: db,
			id: "2004",
			title: "Plain Hidden",
			fandoms: ["Blocked Fandom"]
		)

		ArticlesDatabase.keepProtectedWorksVisible = false
		_ = await db.addTagIgnoreRuleAsync(kind: .fandom, value: "Blocked Fandom")
		let impactWithProtectionDisabled = await db.tagIgnoreImpactAsync(kind: .fandom, value: "Blocked Fandom")
		#expect(impactWithProtectionDisabled.totalCount == 4)
		#expect(impactWithProtectionDisabled.unreadCount == 4)

		// Disabled: all matching works are hidden regardless of star/love/progress.
		let hiddenAll = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(hiddenAll.isEmpty)
		#expect(await db.hiddenArticleCountAsync() == 4)
		let hiddenFeed = await db.fetchHiddenArticlesAsync()
		#expect(hiddenFeed.count == 4)

		// Enabled (true): starred/loved/started works remain visible.
		ArticlesDatabase.keepProtectedWorksVisible = true
		let impactWithProtectionEnabled = await db.tagIgnoreImpactAsync(kind: .fandom, value: "Blocked Fandom")
		#expect(impactWithProtectionEnabled.totalCount == 1)
		#expect(impactWithProtectionEnabled.unreadCount == 1)
		let visible = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(Set(visible.map(\.articleID)) == Set(["2001", "2002", "2003"]))
		let hiddenCount = await db.hiddenArticleCountAsync()
		#expect(hiddenCount == 1)
	}

	@Test func crossoverAllowlistKeepsMatchingCrossoversVisible() async {
		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(
			into: db,
			id: "3001",
			title: "Solo Blocked",
			fandoms: ["Blocked Fandom"]
		)
		_ = await insertSampleArticle(
			into: db,
			id: "3002",
			title: "Crossover Rescued",
			fandoms: ["Allowed Fandom", "Blocked Fandom"]
		)
		_ = await insertSampleArticle(
			into: db,
			id: "3003",
			title: "Explicitly Ignored Crossover",
			fandoms: ["Allowed Fandom", "Blocked Fandom"]
		)

		_ = await db.addTagIgnoreRuleAsync(kind: .fandom, value: "Blocked Fandom")
		_ = await db.addTagIgnoreRuleAsync(kind: .work, value: "3003", label: "Explicitly Ignored Crossover")
		let hiddenBeforeAllowlist = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(hiddenBeforeAllowlist.isEmpty)

		_ = await db.addTagAllowlistRuleAsync(kind: .fandom, value: "Allowed Fandom")
		let visibleAfterAllowlist = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(visibleAfterAllowlist.map(\.articleID) == ["3002"])
		#expect(await db.hiddenArticleCountAsync() == 2)

		await db.clearAllTagAllowlistRulesAsync()
		let visibleAfterClear = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(visibleAfterClear.isEmpty)
	}

	@Test func ignoredFandomHidesEveryMatchingCrossoverWithoutAnAllowlist() async {
		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(
			into: db,
			id: "4001",
			title: "Crossover One",
			fandoms: ["Blocked Fandom", "Other Fandom One"]
		)
		_ = await insertSampleArticle(
			into: db,
			id: "4002",
			title: "Crossover Two",
			fandoms: ["Other Fandom Two", "Blocked Fandom"]
		)

		let impact = await db.tagIgnoreImpactAsync(kind: .fandom, value: "Blocked Fandom")
		#expect(impact.totalCount == 2)

		_ = await db.addTagIgnoreRuleAsync(kind: .fandom, value: "Blocked Fandom")
		#expect(await db.hiddenArticleCountAsync() == 2)
		#expect(await db.fetchArticlesAsync(feedID: Self.feedID).isEmpty)
	}

	@Test func fandomImpactAndRuleRepairStaleNormalizedTagIndex() async {
		let previous = ArticlesDatabase.keepProtectedWorksVisible
		defer { ArticlesDatabase.keepProtectedWorksVisible = previous }
		ArticlesDatabase.keepProtectedWorksVisible = false

		let db = TestFixtures.makeDatabase()
		let rssFeedID = "https://archiveofourown.org/users/test/works.rss"
		_ = await insertSampleArticle(into: db, id: "4101", title: "RSS Work", feedID: rssFeedID, fandoms: ["Blocked Fandom"])
		db.queue.runInDatabaseSync { database in
			database.executeUpdate(
				"UPDATE tags SET normalizedName = '' WHERE category = 'fandom' AND name = 'Blocked Fandom';",
				withArgumentsIn: []
			)
		}

		let suggestion = await db.fetchTagSuggestionsAsync(
			category: .fandom,
			prefix: "Blocked Fandom",
			limit: 10,
			feedIDs: [rssFeedID],
			includeHidden: true
		)
		#expect(suggestion.first?.articleCount == 1)

		let impact = await db.tagIgnoreImpactAsync(kind: .fandom, value: "Blocked Fandom")
		#expect(impact.totalCount == 1)
		#expect(impact.unreadCount == 1)

		_ = await db.addTagIgnoreRuleAsync(kind: .fandom, value: "Blocked Fandom")
		#expect(await db.hiddenArticleCountAsync() == 1)
		#expect(await db.fetchArticlesAsync(feedID: rssFeedID).isEmpty)
	}

	@Test func workIgnoreRuleHidesMatchingBookKeyAndRespectsProtectedWorks() async {
		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(into: db, id: "99001", title: "Work To Hide")
		_ = await insertSampleArticle(into: db, id: "99002", title: "Other Work")

		let impact = await db.tagIgnoreImpactAsync(kind: .work, value: "99001")
		#expect(impact.totalCount == 1)
		#expect(impact.unreadCount == 1)

		let rule = await db.addTagIgnoreRuleAsync(kind: .work, value: "99001", label: "Work To Hide")
		#expect(rule?.label == "Work To Hide")

		let visible = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(visible.map(\.articleID) == ["99002"])

		if let rule {
			await db.removeTagIgnoreRuleAsync(ruleID: rule.ruleID)
		}
		let restored = await db.fetchArticlesAsync(feedID: Self.feedID)
		#expect(restored.count == 2)
	}

	@Test func titleSubstringRulesFilterPodficAndBracketedArtWithoutBroadMatches() async {
		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(into: db, id: "t1", title: "[Podfic] Rainy Day", read: false)
		_ = await insertSampleArticle(into: db, id: "t2", title: "My Podfic of Starlight", read: true)
		_ = await insertSampleArticle(into: db, id: "t3", title: "[Art] Character Sketch", read: false)
		_ = await insertSampleArticle(into: db, id: "t4", title: "Heart of Gold (Part 1)", read: false)
		_ = await insertSampleArticle(into: db, id: "t5", title: "Regular Story", fandoms: ["Allowed Fandom"], read: false)
		_ = await insertSampleArticle(into: db, id: "t6", title: "[ART] Allowed Crossover", fandoms: ["Allowed Fandom"], read: false)

		let podficImpact = await db.tagIgnoreImpactAsync(kind: .title, value: "podfic")
		#expect(podficImpact.totalCount == 2)
		#expect(podficImpact.unreadCount == 1)

		let artImpact = await db.tagIgnoreImpactAsync(kind: .title, value: "[art]")
		#expect(artImpact.totalCount == 2)
		#expect(artImpact.unreadCount == 2)

		let podficRule = await db.addTagIgnoreRuleAsync(kind: .title, value: "podfic")
		let artRule = await db.addTagIgnoreRuleAsync(kind: .title, value: "[art]")
		#expect(podficRule != nil)
		#expect(artRule != nil)
		#expect(artRule?.normalizedValue == "[art]")

		let visibleAfterAdd = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleAfterAdd.map(\.articleID).sorted() == ["t4", "t5"])

		// Allowlist overrides title rules just like tag rules.
		_ = await db.addTagAllowlistRuleAsync(kind: .fandom, value: "Allowed Fandom")
		let visibleWithAllowlist = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleWithAllowlist.map(\.articleID).sorted() == ["t4", "t5", "t6"])

		// Removing the podfic rule restores podfic works while keeping [art] hidden.
		if let podficRule {
			await db.removeTagIgnoreRuleAsync(ruleID: podficRule.ruleID)
		}
		let visibleAfterRemove = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleAfterRemove.map(\.articleID).sorted() == ["t1", "t2", "t4", "t5", "t6"])
	}

	@Test func titleSubstringRulesRespectProtectedWorksAndDeduplicateNormalizedValues() async {
		let previousProtection = ArticlesDatabase.keepProtectedWorksVisible
		defer { ArticlesDatabase.keepProtectedWorksVisible = previousProtection }

		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(into: db, id: "tp1", title: "[Podfic] Starred Story", starred: true)
		_ = await insertSampleArticle(into: db, id: "tp2", title: "[Podfic] Loved Story", loved: true)
		let inProgress = await insertSampleArticle(into: db, id: "tp3", title: "[Podfic] In Progress Story")
		if let inProgress {
			_ = await db.saveReadingProgressAsync(0.35, articleID: inProgress.articleID)
		}
		_ = await insertSampleArticle(into: db, id: "tp4", title: "[Podfic] Unprotected Story")

		let firstRule = await db.addTagIgnoreRuleAsync(kind: .title, value: "  PODFIC  ")
		let duplicateRule = await db.addTagIgnoreRuleAsync(kind: .title, value: "podfic")
		#expect(firstRule != nil)
		#expect(firstRule?.normalizedValue == "podfic")
		#expect(duplicateRule?.ruleID == firstRule?.ruleID)

		ArticlesDatabase.keepProtectedWorksVisible = true
		let visibleWhenProtected = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleWhenProtected.map(\.articleID).sorted() == ["tp1", "tp2", "tp3"])

		ArticlesDatabase.keepProtectedWorksVisible = false
		let visibleWhenUnprotected = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleWhenUnprotected.isEmpty)
	}

	@Test func titleRulesFoldDiacriticsAndWhitespaceAndReevaluateOnTitleUpdates() async {
		let db = TestFixtures.makeDatabase()
		_ = await insertSampleArticle(into: db, id: "td1", title: "Café au Lait")
		_ = await insertSampleArticle(into: db, id: "td2", title: "Slow   Burn\tSpecial")
		_ = await insertSampleArticle(into: db, id: "td3", title: "AO3 Work td3")
		_ = await insertSampleArticle(into: db, id: "td4", title: "AO3 Work td4")

		let cafeImpact = await db.tagIgnoreImpactAsync(kind: .title, value: "Café")
		#expect(cafeImpact.totalCount == 1)

		let spaceImpact = await db.tagIgnoreImpactAsync(kind: .title, value: "slow burn")
		#expect(spaceImpact.totalCount == 1)

		_ = await db.addTagIgnoreRuleAsync(kind: .title, value: "Café")
		_ = await db.addTagIgnoreRuleAsync(kind: .title, value: "slow burn")

		let visibleInitially = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleInitially.map(\.articleID).sorted() == ["td3", "td4"])

		// Updating a stub title via saveUpdatedArticle (updateAsync) triggers title ignore re-evaluation.
		_ = await insertSampleArticle(into: db, id: "td3", title: "Midnight Café Chronicles")
		let visibleAfterSaveUpdate = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleAfterSaveUpdate.map(\.articleID) == ["td4"])

		// Updating a stub title via updateAO3Metadata triggers title ignore re-evaluation.
		await db.updateAO3Metadata(AO3MetadataUpdate(title: "The  Slow   Burn Anthology"), forWorkID: "td4")
		let visibleAfterMetadataUpdate = await db.fetchArticlesAsync(feedIDs: [Self.feedID])
		#expect(visibleAfterMetadataUpdate.isEmpty)
	}
}
