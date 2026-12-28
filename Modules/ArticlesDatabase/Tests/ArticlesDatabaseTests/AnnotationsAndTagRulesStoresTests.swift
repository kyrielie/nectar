//
//  AnnotationsAndTagRulesStoresTests.swift
//  ArticlesDatabaseTests
//
//  Verifies the scoped AnnotationsStore and TagRulesStore facades and
//  protocol conformances on ArticlesDatabase.
//

import Foundation
import Testing
import Articles
@testable import ArticlesDatabase

@Suite("AnnotationsStore and TagRulesStore", .serialized)
@MainActor
struct AnnotationsAndTagRulesStoresTests {

	@Test("AnnotationsStore satisfies AnnotationsStoring for CRUD and note/color updates")
	func annotationsStoreRoundTrip() async {
		let db = TestFixtures.makeDatabase()
		let store: any AnnotationsStoring = db.annotations

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		let annotation = Annotation(
			annotationID: "store-annot-1",
			articleID: "article-store-1",
			bookKey: "ao3-work:99999",
			quoteExact: "test quote",
			quotePrefix: "before ",
			quoteSuffix: " after",
			startOffset: 5,
			endOffset: 15,
			color: .yellow,
			note: "first note",
			chapterTitle: "Chapter 1",
			createdAt: now,
			updatedAt: now
		)

		await store.saveAnnotation(annotation)
		let byArticle = await store.fetchAnnotations(articleID: "article-store-1")
		#expect(byArticle.count == 1)
		#expect(byArticle[0].note == "first note")

		await store.updateAnnotationNote(annotationID: "store-annot-1", note: "second note")
		await store.updateAnnotationColor(annotationID: "store-annot-1", color: .green)
		let all = await store.fetchAllAnnotations()
		#expect(all.first?.note == "second note")
		#expect(all.first?.color == .green)

		await store.deleteAnnotation(annotationID: "store-annot-1")
		#expect((await store.fetchAllAnnotations()).isEmpty)
	}

	@Test("TagRulesStore satisfies TagRulesStoring for ignore and allowlist rule mutations")
	func tagRulesStoreRoundTrip() async {
		let db = TestFixtures.makeDatabase()
		let store: any TagRulesStoring = db.tagRules

		let ignore = await store.addTagIgnoreRuleAsync(kind: .warning, value: "Major Character Death")
		#expect(ignore != nil)
		#expect((await store.fetchTagIgnoreRulesAsync()).count == 1)

		let allow = await store.addTagAllowlistRuleAsync(kind: .fandom, value: "Test Fandom")
		#expect(allow != nil)
		#expect((await store.fetchTagAllowlistRulesAsync()).count == 1)

		await store.removeTagIgnoreRuleAsync(kind: .warning, value: "Major Character Death")
		await store.clearAllTagAllowlistRulesAsync()

		#expect((await store.fetchTagIgnoreRulesAsync()).isEmpty)
		#expect((await store.fetchTagAllowlistRulesAsync()).isEmpty)
	}
}
