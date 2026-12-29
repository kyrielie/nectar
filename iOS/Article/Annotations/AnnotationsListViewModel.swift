//
//  AnnotationsListViewModel.swift
//  Nectar
//
//  ObservableObject view model owning annotation loading, grouping,
//  client-side search filtering, sorting, and deletion for AnnotationsListView.
//

import Foundation
import Articles
import AnnotationsKit
import Account

@MainActor
final class AnnotationsListViewModel: ObservableObject {

	let account: Account
	@Published private(set) var bookSections: [AnnotationsListView.BookSection] = []
	@Published private(set) var isLoading = true
	@Published var selectedScope: AnnotationsListView.Scope
	@Published var searchText = ""
	@Published var collapsedGroupKeys: Set<AnnotationsListView.GroupKey> = []
	private var loadGeneration: UInt64 = 0

	init(account: Account, scope: AnnotationsListView.Scope) {
		self.account = account
		self.selectedScope = scope
	}

	var filteredBookSections: [AnnotationsListView.BookSection] {
		Self.filter(sections: bookSections, searchText: searchText)
	}

	nonisolated static func filter(
		sections: [AnnotationsListView.BookSection],
		searchText: String
	) -> [AnnotationsListView.BookSection] {
		guard !searchText.isEmpty else { return sections }
		return sections.compactMap { section -> AnnotationsListView.BookSection? in
			let chapterGroups = section.chapterGroups.compactMap { group -> AnnotationsListView.AnnotationGroup? in
				let rows = group.rows.filter { row in
					row.annotation.quoteExact.localizedStandardContains(searchText)
					|| (row.annotation.note?.localizedStandardContains(searchText) ?? false)
					|| (row.annotation.replacementText?.localizedStandardContains(searchText) ?? false)
					|| row.articleTitle.localizedStandardContains(searchText)
					|| (row.articleAuthors?.localizedStandardContains(searchText) ?? false)
				}
				guard !rows.isEmpty else { return nil }
				return AnnotationsListView.AnnotationGroup(key: group.key, heading: group.heading, rows: rows)
			}
			guard !chapterGroups.isEmpty else { return nil }
			return AnnotationsListView.BookSection(
				bookOrArticleID: section.bookOrArticleID,
				title: section.title,
				authors: section.authors,
				chapterGroups: chapterGroups
			)
		}
	}

	nonisolated static func buildBookSections(
		annotations: [Annotation],
		articles: [Article],
		sortOrder: AnnotationsListView.SortOrder
	) -> [AnnotationsListView.BookSection] {
		let existingArticleIDs = Set(articles.map(\.articleID))
		let visibleAnnotations = AnnotationsListView.filterExistingArticles(annotations, existingArticleIDs: existingArticleIDs)
		guard !visibleAnnotations.isEmpty else { return [] }

		let fallbackUntitled = NSLocalizedString("Untitled", comment: "Fallback article title")
		let titlesByArticleID = Dictionary(uniqueKeysWithValues: articles.map { ($0.articleID, $0.title ?? fallbackUntitled) })
		let authorsByArticleID = Dictionary(uniqueKeysWithValues: articles.map { article -> (String, String?) in
			let names = (article.authors ?? []).compactMap(\.name).sorted()
			return (article.articleID, names.isEmpty ? nil : names.joined(separator: ", "))
		})
		let linksByArticleID = Dictionary(uniqueKeysWithValues: articles.map { ($0.articleID, $0.preferredLink) })

		func normalizedChapterTitle(_ chapterTitle: String?) -> String? {
			guard let trimmed = chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
				return nil
			}
			return trimmed
		}

		func leadingInteger(in string: String) -> Int? {
			var digits = ""
			for character in string {
				if character.isNumber {
					digits.append(character)
				} else if !digits.isEmpty {
					break
				}
			}
			return digits.isEmpty ? nil : Int(digits)
		}

		func chapterSortOrder(_ chapterTitle: String?) -> Int {
			guard let chapterTitle else { return Int.min }
			return leadingInteger(in: chapterTitle) ?? Int.max
		}

		let rowsByGroupKey = Dictionary(grouping: visibleAnnotations) { annotation in
			AnnotationsListView.GroupKey(
				bookOrArticleID: annotation.bookKey ?? annotation.articleID,
				chapterTitle: normalizedChapterTitle(annotation.chapterTitle)
			)
		}
		let chapterGroups = rowsByGroupKey.map { key, groupAnnotations -> AnnotationsListView.AnnotationGroup in
			let sortedAnnotations = groupAnnotations.sorted { $0.createdAt > $1.createdAt }
			let fallbackTitle = sortedAnnotations
				.lazy
				.compactMap { titlesByArticleID[$0.articleID] }
				.first ?? fallbackUntitled
			let heading = key.chapterTitle ?? fallbackTitle
			let rows = sortedAnnotations.map {
				AnnotationsListView.Row(
					annotation: $0,
					articleAuthors: authorsByArticleID[$0.articleID].flatMap { $0 },
					articleTitle: titlesByArticleID[$0.articleID] ?? fallbackUntitled,
					articleLink: linksByArticleID[$0.articleID].flatMap { $0 }
				)
			}
			return AnnotationsListView.AnnotationGroup(key: key, heading: heading, rows: rows)
		}

		let chapterGroupsByBook = Dictionary(grouping: chapterGroups, by: \.key.bookOrArticleID)
		let sections = chapterGroupsByBook.map { bookOrArticleID, groupsForBook -> AnnotationsListView.BookSection in
			let orderedGroups = groupsForBook.sorted { lhs, rhs in
				let lhsOrder = chapterSortOrder(lhs.key.chapterTitle)
				let rhsOrder = chapterSortOrder(rhs.key.chapterTitle)
				if lhsOrder != rhsOrder {
					return lhsOrder < rhsOrder
				}
				return lhs.heading < rhs.heading
			}
			let anyRow = orderedGroups.lazy.flatMap(\.rows).first
			let title = anyRow.map { titlesByArticleID[$0.annotation.articleID] ?? fallbackUntitled } ?? fallbackUntitled
			let authors = anyRow.flatMap { authorsByArticleID[$0.annotation.articleID].flatMap { $0 } }
			return AnnotationsListView.BookSection(
				bookOrArticleID: bookOrArticleID,
				title: title,
				authors: authors,
				chapterGroups: orderedGroups
			)
		}

		return AnnotationsListView.resort(sections: sections, by: sortOrder)
	}

	func loadRows(sortOrder: AnnotationsListView.SortOrder) async {
		loadGeneration &+= 1
		let generation = loadGeneration
		let scope = selectedScope
		isLoading = true

		let annotations: [Annotation]
		switch scope {
		case .chapter(let articleID, _):
			annotations = await account.annotations.fetchAnnotations(forArticleID: articleID)
		case .book(let bookKey):
			annotations = await account.annotations.fetchAnnotations(forBookKey: bookKey)
		case .everything:
			annotations = await account.annotations.fetchAllAnnotations()
		}
		guard generation == loadGeneration, !Task.isCancelled else { return }

		guard !annotations.isEmpty else {
			bookSections = []
			isLoading = false
			return
		}

		let articleIDs = Set(annotations.map(\.articleID))
		let hiddenIDs: Set<String>
		if case .everything = scope {
			hiddenIDs = await account.tagRules.hiddenArticleIDsAsync(among: articleIDs)
			guard generation == loadGeneration, !Task.isCancelled else { return }
		} else {
			hiddenIDs = []
		}
		let visibleArticleIDs = articleIDs.subtracting(hiddenIDs)
		let visibleAnnotations = hiddenIDs.isEmpty ? annotations : annotations.filter { !hiddenIDs.contains($0.articleID) }
		guard !visibleAnnotations.isEmpty else {
			bookSections = []
			isLoading = false
			return
		}

		let articles = await account.fetchArticlesAsync(articleIDs: visibleArticleIDs, includeContent: false)
		guard generation == loadGeneration, !Task.isCancelled else { return }
		bookSections = Self.buildBookSections(annotations: visibleAnnotations, articles: Array(articles), sortOrder: sortOrder)
		isLoading = false
	}

	func resort(by sortOrder: AnnotationsListView.SortOrder) {
		bookSections = AnnotationsListView.resort(sections: bookSections, by: sortOrder)
	}

	func delete(_ annotation: Annotation, onDeleteAnnotation: ((Annotation) -> Void)?) {
		onDeleteAnnotation?(annotation)
		let workTitle = bookSections.first { section in
			section.chapterGroups.contains { group in
				group.rows.contains { $0.annotation.annotationID == annotation.annotationID }
			}
		}?.title
		for sectionIndex in bookSections.indices {
			let updatedChapterGroups = bookSections[sectionIndex].chapterGroups.map { group in
				AnnotationsListView.AnnotationGroup(
					key: group.key,
					heading: group.heading,
					rows: group.rows.filter { $0.annotation.annotationID != annotation.annotationID }
				)
			}.filter { !$0.rows.isEmpty }
			bookSections[sectionIndex] = AnnotationsListView.BookSection(
				bookOrArticleID: bookSections[sectionIndex].bookOrArticleID,
				title: bookSections[sectionIndex].title,
				authors: bookSections[sectionIndex].authors,
				chapterGroups: updatedChapterGroups
			)
		}
		bookSections.removeAll { $0.chapterGroups.isEmpty }
		Task {
			await account.annotations.deleteAnnotation(annotationID: annotation.annotationID)
			ActivityHistoryRecorder.recordAnnotation(
				annotationID: annotation.annotationID,
				workID: annotation.articleID,
				bookKey: annotation.bookKey,
				action: "deleted",
				excerpt: String(annotation.quoteExact.prefix(120)),
				hasNote: annotation.note != nil,
				title: workTitle
			)
		}
	}
}
