//
//  WorkIdentity.swift
//  ArticlesDatabase
//
//  Canonical workID derivation for Schema v6 normalized works.
//

import Foundation
import Articles
import RSParser

public enum WorkIdentity {
	/// Computes the canonical `works.workID` using 4 deterministic branches:
	/// 1. AO3 work (`ao3WorkID` non-empty, or `bookKey` starts with `"ao3-work:"`): `"ao3-work:\(id)"`
	/// 2. Unfetched series placeholder (`uniqueID.hasPrefix("series-placeholder-")`): `uniqueID`
	/// 3. Ambrosia non-AO3 book (`isAmbrosiaItem == true` and no `ao3WorkID`): `"ambrosia:\(uniqueID)"`
	/// 4. Generic RSS/Atom/JSON feed item: `"feed-item:\(Article.calculatedArticleID(feedID: feedID, uniqueID: uniqueID))"`
	public static func workID(
		feedID: String,
		uniqueID: String,
		ao3WorkID: String? = nil,
		bookKey: String? = nil,
		isAmbrosiaItem: Bool = false
	) -> String {
		if let ao3WorkID, !ao3WorkID.isEmpty {
			return "ao3-work:\(ao3WorkID)"
		}
		if let bookKey, bookKey.hasPrefix("ao3-work:") {
			let suffix = String(bookKey.dropFirst("ao3-work:".count))
			if !suffix.isEmpty {
				return "ao3-work:\(suffix)"
			}
		}
		if uniqueID.hasPrefix("series-placeholder-") {
			return uniqueID
		}
		if isAmbrosiaItem {
			return "ambrosia:\(uniqueID)"
		}
		let legacyArticleID = Article.calculatedArticleID(feedID: feedID, uniqueID: uniqueID)
		return "feed-item:\(legacyArticleID)"
	}

	public static func workID(for parsedItem: ParsedItem, feedID: String) -> String {
		return workID(
			feedID: feedID,
			uniqueID: parsedItem.uniqueID,
			ao3WorkID: parsedItem.ao3WorkID,
			bookKey: parsedItem.bookKey,
			isAmbrosiaItem: parsedItem.isAmbrosiaItem
		)
	}
}
