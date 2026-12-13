//
//  Feed+TimelineSort.swift
//  Nectar
//

import Foundation
import Account
import AO3Kit

extension Feed {

	enum TimelineSortMode: Hashable, Sendable {
		case fromURL
		case global
		case custom
	}

	/// Stored in `timelineSortFieldRawValue` to represent an explicit user
	/// choice of "Global" on a shelf that would otherwise default to URL-inferred
	/// sorting. Uses `-1` so no database schema migration is required.
	static let globalSortSentinel = -1

	var timelineSortField: ArticleSorter.SortField? {
		get {
			guard let rawValue = timelineSortFieldRawValue, rawValue != Self.globalSortSentinel else {
				return nil
			}
			return ArticleSorter.SortField(rawValue: rawValue)
		}
		set {
			timelineSortFieldRawValue = newValue?.rawValue
		}
	}

	var timelineSortDirection: ComparisonResult? {
		get {
			guard let rawValue = timelineSortDirectionRawValue else {
				return nil
			}
			return ComparisonResult(rawValue: rawValue)
		}
		set {
			timelineSortDirectionRawValue = newValue?.rawValue
		}
	}

	var inferredTimelineSort: (field: ArticleSorter.SortField, direction: ComparisonResult)? {
		guard !isManualImportShelf,
		      let parsedURL = URL(string: url),
		      let inferred = AO3Link.inferredSortOrder(for: parsedURL) else {
			return nil
		}
		let field: ArticleSorter.SortField
		switch inferred.column {
		case .author: field = .author
		case .title: field = .title
		case .datePosted, .dateUpdated: field = .date
		case .dateBookmarked: field = .dateBookmarked
		case .wordCount: field = .wordCount
		case .hits: field = .hitCount
		case .kudos: field = .kudosCount
		case .comments: field = .commentCount
		case .bookmarks: field = .bookmarkCount
		}
		let direction: ComparisonResult = inferred.direction == .ascending ? .orderedAscending : .orderedDescending
		return (field, direction)
	}

	var supportsURLInferredSort: Bool {
		inferredTimelineSort != nil
	}

	var timelineSortMode: TimelineSortMode {
		if timelineSortFieldRawValue == Self.globalSortSentinel {
			return .global
		}
		if timelineSortField != nil || timelineSortDirection != nil {
			return .custom
		}
		return supportsURLInferredSort ? .fromURL : .global
	}

	var hasCustomSortOrder: Bool {
		timelineSortMode == .custom
	}

	func setTimelineSortMode(
		_ mode: TimelineSortMode,
		customField: ArticleSorter.SortField? = nil,
		customDirection: ComparisonResult? = nil
	) {
		switch mode {
		case .fromURL:
			timelineSortFieldRawValue = nil
			timelineSortDirectionRawValue = nil
		case .global:
			timelineSortFieldRawValue = supportsURLInferredSort ? Self.globalSortSentinel : nil
			timelineSortDirectionRawValue = nil
		case .custom:
			if let customField {
				timelineSortField = customField
			}
			if let customDirection {
				timelineSortDirection = customDirection
			}
		}
	}

	func resetSortOrderToDefault() {
		timelineSortFieldRawValue = nil
		timelineSortDirectionRawValue = nil
	}

	func effectiveTimelineSort(
		globalField: ArticleSorter.SortField,
		globalDirection: ComparisonResult
	) -> (field: ArticleSorter.SortField, direction: ComparisonResult) {
		switch timelineSortMode {
		case .custom:
			return (timelineSortField ?? globalField, timelineSortDirection ?? globalDirection)
		case .fromURL:
			if let inferred = inferredTimelineSort {
				return inferred
			}
			return (globalField, globalDirection)
		case .global:
			return (globalField, globalDirection)
		}
	}
}
