//
//  AnnotationsListViewModelTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
import Articles
import AnnotationsKit
@testable import Nectar

@Suite("AnnotationsListViewModel")
struct AnnotationsListViewModelTests {

	@Test("buildBookSections orders chapters numerically and applies title/author sorting")
	func buildBookSectionsOrdersChaptersAndSortsBooks() {
		let t1 = Date(timeIntervalSince1970: 1_700_000_000)
		let t2 = Date(timeIntervalSince1970: 1_700_000_100)

		let a1 = makeAnnotation(id: "an-1", articleID: "art-1", bookKey: "bk-1", chapterTitle: "Chapter 10", quote: "Ten", createdAt: t1)
		let a2 = makeAnnotation(id: "an-2", articleID: "art-1", bookKey: "bk-1", chapterTitle: "Chapter 2", quote: "Two", createdAt: t2)
		let a3 = makeAnnotation(id: "an-3", articleID: "art-2", bookKey: "bk-2", chapterTitle: nil, quote: "Front matter", createdAt: t1)

		let art1 = makeArticle(id: "art-1", title: "Zeta Story", authorName: "Beta Author", bookKey: "bk-1")
		let art2 = makeArticle(id: "art-2", title: "Alpha Story", authorName: nil, bookKey: "bk-2")

		let byTitle = AnnotationsListViewModel.buildBookSections(annotations: [a1, a2, a3], articles: [art1, art2], sortOrder: .title)
		#expect(byTitle.map(\.title) == ["Alpha Story", "Zeta Story"])
		#expect(byTitle[1].chapterGroups.map(\.heading) == ["Chapter 2", "Chapter 10"])

		let byAuthor = AnnotationsListViewModel.buildBookSections(annotations: [a1, a2, a3], articles: [art1, art2], sortOrder: .author)
		// Unattributed books sort after attributed books
		#expect(byAuthor.map(\.title) == ["Zeta Story", "Alpha Story"])
	}

	@Test("filter(sections:searchText:) matches quote, note, title, and author and drops empty sections")
	func filterSectionsMatchesClientSideQuery() {
		let t1 = Date(timeIntervalSince1970: 1_700_000_000)
		let a1 = makeAnnotation(id: "an-1", articleID: "art-1", bookKey: "bk-1", chapterTitle: "Chapter 1", quote: "The lantern glowed", note: "Important motif", createdAt: t1)
		let a2 = makeAnnotation(id: "an-2", articleID: "art-2", bookKey: "bk-2", chapterTitle: "Chapter 1", quote: "Unrelated text", note: nil, createdAt: t1)

		let art1 = makeArticle(id: "art-1", title: "Lantern Keep", authorName: "Jane Doe", bookKey: "bk-1")
		let art2 = makeArticle(id: "art-2", title: "Other Tale", authorName: "John Smith", bookKey: "bk-2")

		let sections = AnnotationsListViewModel.buildBookSections(annotations: [a1, a2], articles: [art1, art2], sortOrder: .title)

		let byNote = AnnotationsListViewModel.filter(sections: sections, searchText: "motif")
		#expect(byNote.count == 1)
		#expect(byNote.first?.title == "Lantern Keep")

		let byAuthor = AnnotationsListViewModel.filter(sections: sections, searchText: "John Smith")
		#expect(byAuthor.count == 1)
		#expect(byAuthor.first?.title == "Other Tale")

		let empty = AnnotationsListViewModel.filter(sections: sections, searchText: "nonexistent-term")
		#expect(empty.isEmpty)
	}

	private func makeAnnotation(id: String, articleID: String, bookKey: String, chapterTitle: String?, quote: String, note: String? = nil, createdAt: Date) -> Annotation {
		Annotation(
			annotationID: id,
			articleID: articleID,
			bookKey: bookKey,
			quoteExact: quote,
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: quote.count,
			color: .yellow,
			note: note,
			chapterTitle: chapterTitle,
			createdAt: createdAt,
			updatedAt: createdAt
		)
	}

	private func makeArticle(id: String, title: String, authorName: String?, bookKey: String) -> Article {
		let status = ArticleStatus(articleID: id, read: false, starred: false, dateArrived: Date())
		let authors: Set<Author>? = authorName.flatMap { name in
			Author(authorID: "auth-\(id)", name: name, url: nil, avatarURL: nil, emailAddress: nil).map { [$0] }
		}
		return Article(
			accountID: "acct",
			articleID: id,
			feedID: "feed",
			uniqueID: id,
			title: title,
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: authors,
			bookKey: bookKey,
			status: status
		)
	}
}
