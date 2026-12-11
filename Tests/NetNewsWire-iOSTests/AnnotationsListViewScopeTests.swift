//
//  AnnotationsListViewScopeTests.swift
//  NetNewsWire-iOSTests
//
//  Coverage for the text-replacement feature's "Consolidated viewer"
//  tab-switcher requirement (see the feature's own implementation
//  plan's "Tests" section: "the combined viewer... defaults to This
//  book; opened from Settings defaults to All; both tabs are reachable
//  and correctly scoped from either entry point"), plus Part 2's
//  chapter/book tab retargeting (.chapter is now "This Chapter", .book
//  is "This Work", and .everything is reached from Settings ->
//  Reading Activity -> All Highlights rather than a tab or toolbar push -- see
//  AnnotationsListView.swift's own header comment).
//
//  Exercises AnnotationsListView.resolvedBookKey(for:)/
//  resolvedArticleID(for:)/showsTabSwitcher(bookKey:) directly --
//  static functions, not instance methods -- rather than constructing a
//  real AnnotationsListView. Constructing one requires a
//  real Account, and Account's only initializer is internal to the
//  Account module; the one existing factory for a real, disk-backed
//  test Account (TestAccountManager, Modules/Account/Tests/AccountTests)
//  lives inside that module's own test target and isn't reachable from
//  this one, and this target has no working precedent for constructing
//  an Account otherwise (confirmed: no other file under
//  Tests/NetNewsWire-iOSTests does). These static functions carry
//  the entire "which tab does this default to, and is the switcher even
//  offered" decision the plan's requirement is actually about, so
//  testing them directly is equivalent coverage without that
//  dependency -- see each function's own doc comment in
//  AnnotationsListView.swift.
//

import Testing
import Foundation
import Articles
@testable import Nectar

@MainActor @Suite struct AnnotationsListViewScopeTests {

	@Test("scope: .chapter(articleID:bookKey:) resolves to that bookKey")
	func chapterScopeResolvesToItsBookKey() {
		#expect(AnnotationsListView.resolvedBookKey(for: .chapter(articleID: "article-1", bookKey: "test-book-key")) == "test-book-key")
	}

	@Test("scope: .chapter(articleID:bookKey:) with a nil bookKey resolves to nil")
	func chapterScopeWithNilBookKeyResolvesToNilBookKey() {
		#expect(AnnotationsListView.resolvedBookKey(for: .chapter(articleID: "article-1", bookKey: nil)) == nil)
	}

	@Test("scope: .book(bookKey:) resolves to that bookKey")
	func bookScopeResolvesToItsBookKey() {
		#expect(AnnotationsListView.resolvedBookKey(for: .book(bookKey: "test-book-key")) == "test-book-key")
	}

	@Test("scope: .everything resolves to a nil bookKey")
	func everythingScopeResolvesToNilBookKey() {
		#expect(AnnotationsListView.resolvedBookKey(for: .everything) == nil)
	}

	@Test("scope: .chapter(articleID:bookKey:) resolves to that articleID")
	func chapterScopeResolvesToItsArticleID() {
		#expect(AnnotationsListView.resolvedArticleID(for: .chapter(articleID: "article-1", bookKey: "test-book-key")) == "article-1")
	}

	@Test("scope: .book(bookKey:) resolves to a nil articleID")
	func bookScopeResolvesToNilArticleID() {
		#expect(AnnotationsListView.resolvedArticleID(for: .book(bookKey: "test-book-key")) == nil)
	}

	@Test("scope: .everything resolves to a nil articleID")
	func everythingScopeResolvesToNilArticleID() {
		#expect(AnnotationsListView.resolvedArticleID(for: .everything) == nil)
	}

	@Test("a non-nil bookKey (the in-context toolbar entry point) offers the tab switcher")
	func nonNilBookKeyOffersTabSwitcher() {
		#expect(AnnotationsListView.showsTabSwitcher(bookKey: "test-book-key") == true)
	}

	@Test("a nil bookKey (the Settings entry point) does not offer the tab switcher -- there is no This Book to switch to")
	func nilBookKeyHidesTabSwitcher() {
		#expect(AnnotationsListView.showsTabSwitcher(bookKey: nil) == false)
	}

	@Test("filterExistingArticles hides annotations whose owning article was deleted")
	func filterExistingArticlesDropsDeletedWorks() {
		let now = Date()
		let live = Annotation(
			annotationID: "a-live",
			articleID: "art-1",
			bookKey: "book-1",
			quoteExact: "hello",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 5,
			color: .yellow,
			note: nil,
			createdAt: now,
			updatedAt: now
		)
		let deleted = Annotation(
			annotationID: "a-deleted",
			articleID: "art-deleted",
			bookKey: "book-deleted",
			quoteExact: "gone",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 4,
			color: .blue,
			note: nil,
			createdAt: now,
			updatedAt: now
		)
		let filtered = AnnotationsListView.filterExistingArticles([live, deleted], existingArticleIDs: ["art-1"])
		#expect(filtered.map(\.annotationID) == ["a-live"])
	}

	@Test("SettingsSearchIndex indexes All Highlights as a top-level Reading Activity destination")
	func settingsSearchFindsAllHighlights() {
		let matches = SettingsSearchIndex.results(for: "All Highlights")
		#expect(matches.contains { $0.destination == .allHighlights })
	}

	@Test("textEditBaseParameters preserves canonical originalText and computes liveEndOffset on a second edit")
	func textEditBaseParametersPreservesOriginalTextAndLiveEndOffset() {
		let now = Date()
		let firstEdit = Annotation(
			annotationID: "a-1",
			articleID: "art-1",
			bookKey: "book-1",
			quoteExact: "cat",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 10,
			endOffset: 13,
			color: .yellow,
			note: nil,
			hasHighlight: true,
			originalText: nil,
			replacementText: nil,
			createdAt: now,
			updatedAt: now
		)
		let firstParams = WebViewController.textEditBaseParameters(for: firstEdit)
		#expect(firstParams.originalText == "cat")
		#expect(firstParams.liveEndOffset == 13)

		let secondEdit = Annotation(
			annotationID: "a-1",
			articleID: "art-1",
			bookKey: "book-1",
			quoteExact: "cat",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 10,
			endOffset: 13,
			color: .yellow,
			note: nil,
			hasHighlight: true,
			originalText: "cat",
			replacementText: "elephant",
			createdAt: now,
			updatedAt: now
		)
		let secondParams = WebViewController.textEditBaseParameters(for: secondEdit)
		#expect(secondParams.originalText == "cat")
		#expect(secondParams.liveEndOffset == 18)
	}

	@Test("SortOrder.dateCreated orders book sections by createdAt rather than updatedAt")
	func dateCreatedSortUsesCreatedAtNotUpdatedAt() {
		let olderCreatedNewerUpdated = Annotation(
			annotationID: "a-old",
			articleID: "art-1",
			bookKey: "book-old",
			quoteExact: "old",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 3,
			color: .yellow,
			note: nil,
			createdAt: Date(timeIntervalSince1970: 1_000),
			updatedAt: Date(timeIntervalSince1970: 9_000)
		)
		let newerCreatedOlderUpdated = Annotation(
			annotationID: "a-new",
			articleID: "art-2",
			bookKey: "book-new",
			quoteExact: "new",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 3,
			color: .blue,
			note: nil,
			createdAt: Date(timeIntervalSince1970: 5_000),
			updatedAt: Date(timeIntervalSince1970: 5_000)
		)
		let oldSection = AnnotationsListView.BookSection(
			bookOrArticleID: "book-old",
			title: "Alpha",
			authors: nil,
			chapterGroups: [
				AnnotationsListView.AnnotationGroup(
					key: AnnotationsListView.GroupKey(bookOrArticleID: "book-old", chapterTitle: nil),
					heading: "Alpha",
					rows: [AnnotationsListView.Row(annotation: olderCreatedNewerUpdated, articleAuthors: nil, articleTitle: "Alpha", articleLink: nil)]
				)
			]
		)
		let newSection = AnnotationsListView.BookSection(
			bookOrArticleID: "book-new",
			title: "Beta",
			authors: nil,
			chapterGroups: [
				AnnotationsListView.AnnotationGroup(
					key: AnnotationsListView.GroupKey(bookOrArticleID: "book-new", chapterTitle: nil),
					heading: "Beta",
					rows: [AnnotationsListView.Row(annotation: newerCreatedOlderUpdated, articleAuthors: nil, articleTitle: "Beta", articleLink: nil)]
				)
			]
		)
		let sorted = AnnotationsListView.resort(sections: [oldSection, newSection], by: .dateCreated)
		#expect(sorted.map(\.bookOrArticleID) == ["book-new", "book-old"])
	}

	@Test("EPUB3Generator.exportableAnnotations excludes un-noted edit-only rows and sorts chronologically")
	func epubExportableAnnotationsFiltersEditOnlyAndSortsChronologically() {
		let editOnlyNoNote = Annotation(
			annotationID: "e-1",
			articleID: "art-1",
			bookKey: "book-1",
			quoteExact: "teh",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 3,
			color: .yellow,
			note: nil,
			hasHighlight: false,
			originalText: "teh",
			replacementText: "the",
			createdAt: Date(timeIntervalSince1970: 1_000),
			updatedAt: Date(timeIntervalSince1970: 1_000)
		)
		let laterHighlight = Annotation(
			annotationID: "h-2",
			articleID: "art-1",
			bookKey: "book-1",
			quoteExact: "second",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 20,
			endOffset: 26,
			color: .blue,
			note: nil,
			hasHighlight: true,
			createdAt: Date(timeIntervalSince1970: 3_000),
			updatedAt: Date(timeIntervalSince1970: 3_000)
		)
		let earlierNotedEdit = Annotation(
			annotationID: "e-2",
			articleID: "art-1",
			bookKey: "book-1",
			quoteExact: "wall",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 10,
			endOffset: 14,
			color: .yellow,
			note: "Author typo",
			hasHighlight: false,
			originalText: "wall",
			replacementText: "door",
			createdAt: Date(timeIntervalSince1970: 2_000),
			updatedAt: Date(timeIntervalSince1970: 2_000)
		)
		let exported = EPUB3Generator.exportableAnnotations(from: [laterHighlight, editOnlyNoNote, earlierNotedEdit])
		#expect(exported.map(\.annotationID) == ["e-2", "h-2"])
	}
}
