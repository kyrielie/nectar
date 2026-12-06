//
//  Feed+TimelineSort.swift
//  Nectar
//

import Foundation
import Account

extension Feed {

	var timelineSortField: ArticleSorter.SortField? {
		get {
			guard let rawValue = timelineSortFieldRawValue else {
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

	var hasCustomSortOrder: Bool {
		timelineSortField != nil || timelineSortDirection != nil
	}

	func resetSortOrderToDefault() {
		timelineSortField = nil
		timelineSortDirection = nil
	}
}
