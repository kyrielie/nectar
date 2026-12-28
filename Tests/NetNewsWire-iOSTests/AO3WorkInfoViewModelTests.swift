//
//  AO3WorkInfoViewModelTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
import Articles
import ArticlesDatabase
import AO3Kit
@testable import Nectar

@MainActor
@Suite("AO3WorkInfoViewModel")
struct AO3WorkInfoViewModelTests {

	@Test("Normalizes rule keys and enforces allowlist category support")
	func ruleKeyAndAllowlistSupport() {
		let keyA = AO3WorkInfoViewModel.ruleKey(category: .fandom, value: "  Star Trek: DS9  ")
		let keyB = AO3WorkInfoViewModel.ruleKey(category: .fandom, value: "star trek: ds9")
		#expect(keyA == keyB)

		#expect(AO3WorkInfoViewModel.supportsAllowlist(for: .fandom))
		#expect(AO3WorkInfoViewModel.supportsAllowlist(for: .relationship))
		#expect(AO3WorkInfoViewModel.supportsAllowlist(for: .character))
		#expect(AO3WorkInfoViewModel.supportsAllowlist(for: .freeform))
		#expect(AO3WorkInfoViewModel.supportsAllowlist(for: .author))
		#expect(!AO3WorkInfoViewModel.supportsAllowlist(for: .rating))
		#expect(!AO3WorkInfoViewModel.supportsAllowlist(for: .warning))
		#expect(!AO3WorkInfoViewModel.supportsAllowlist(for: .category))
	}

	@Test("canCheckForUpdates reflects AO3 work ID presence and anthology exclusion")
	func canCheckForUpdatesGating() {
		let workStatus = ArticleStatus(articleID: "w-1", read: false, starred: false, dateArrived: Date())
		let work = Article(
			accountID: "acct",
			articleID: "w-1",
			feedID: "feed",
			uniqueID: "12345",
			title: "Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:12345",
			status: workStatus
		)
		let workVM = AO3WorkInfoViewModel(article: work)
		#expect(workVM.canCheckForUpdates)

		let nonAO3Status = ArticleStatus(articleID: "w-2", read: false, starred: false, dateArrived: Date())
		let nonAO3 = Article(
			accountID: "acct",
			articleID: "w-2",
			feedID: "feed",
			uniqueID: "rss-1",
			title: "Blog Post",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://example.com/post",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "rss-1",
			status: nonAO3Status
		)
		let nonAO3VM = AO3WorkInfoViewModel(article: nonAO3)
		#expect(!nonAO3VM.canCheckForUpdates)
	}
}
