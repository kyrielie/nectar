//
//  MainTimelineCellData.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 2/6/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import UIKit
import Articles
import ArticlesDatabase
import Images

/// Which controlled vocabulary a `.badges`-mode pill's text came from, for
/// any non-neutral `BadgeColorPalette` tinting. Fandom carries `.fandom` for shape
/// consistency even though it always renders neutral -- there's no AO3-wide
/// color convention for fandom the way there is for rating/warning/category,
/// and picking arbitrary per-fandom colors would read as meaningful when it
/// isn't (or collide once a timeline mixes many fandoms).
enum TimelineIndicatorKind: Equatable, Sendable {
	case lastOpened
	case unread
	case starred
	case loved
}

enum BadgeCategory: Sendable {
	case rating
	case warning
	case category
	case fandom
}

@MainActor struct MainTimelineCellData {

	private static let noText = NSLocalizedString("(No Text)", comment: "No Text")

	let accountID: String
	let articleID: String
	let title: String
	let attributedTitle: NSAttributedString
	let summary: String
	let attributedSummary: NSAttributedString?
	let dateString: String
	let feedName: String
	let byline: String
	let showFeedName: ShowFeedName
	let iconImage: IconImage? // feed icon, user avatar, or favicon
	let showIcon: Bool // Make space even when icon is nil
	let read: Bool
	let starred: Bool
	let loved: Bool
	let isLastOpened: Bool
	let indicatorMode: TimelineStatusIndicatorMode
	let showLastOpenedIndicator: Bool

	var activeIndicators: [TimelineIndicatorKind] {
		var result: [TimelineIndicatorKind] = []
		if showLastOpenedIndicator && isLastOpened {
			result.append(.lastOpened)
		}
		switch indicatorMode {
		case .single:
			if starred {
				result.append(.starred)
			} else if loved {
				result.append(.loved)
			} else if !read {
				result.append(.unread)
			}
		case .stacked:
			if !read { result.append(.unread) }
			if starred { result.append(.starred) }
			if loved { result.append(.loved) }
		}
		return result
	}
	let numberOfLines: Int
	let iconSize: IconSize
	let tagDisplayMode: TagDisplayMode

	/// Fraction (0...1) of the article read, or nil if never opened. The card hides its
	/// progress bar for nil, for 0 (never actually scrolled), and when `read` is true --
	/// showing "100%" on something already marked read is noise, not information.
	let readingProgress: Double?

	// MARK: - Ambrosia extension

	/// "" when the article has no word count (not yet extracted from
	/// `_ambrosia`, or the feed item never had one). Never a placeholder
	/// like "0" — the row must be able to tell "no data" apart from
	/// "confirmed zero," and an empty string renders as nothing rather
	/// than a wrong-looking zero.
	let wordCountString: String

	/// Comma-joined fandom list, truncated for row display. "" when absent.
	let fandomString: String

	/// Comma-joined relationship/character/freeform-tag lists, truncated the
	/// same way as `fandomString`. "" when absent. Plumbed through from
	/// `Article` now so the data is available, but nothing in
	/// `metadataLines`/`metadataBadges` reads these yet -- no Tag Display
	/// mode currently renders relationships, characters, or freeform tags.
	/// This is preparatory: adding them to the actual rendering (and to
	/// `previewArticle`'s example data for exercising that rendering) is
	/// separate, follow-up work.
	let relationshipString: String
	let characterString: String
	let categoryString: String

	/// nil when completion status is unknown (not "confirmed incomplete").
	let isComplete: Bool?
	/// nil when no rating was extracted. An empty array (rating extracted,
	/// explicitly zero warnings) is distinct from nil and both are valid —
	/// callers must render nil as "not available," never as "confirmed
	/// none."
	let ratings: [String]?
	let warnings: [String]?

	/// Raw (untruncated) fandom/category lists, kept alongside the
	/// display-truncated `fandomString`/`categoryString` specifically for
	/// `metadataBadges`, which renders one pill per element rather than the
	/// joined/truncated form `.compact`/`.expanded` want.
	let fandoms: [String]?
	let categories: [String]?

	/// Plain-text metadata line(s) to render, depending on `tagDisplayMode`.
	/// `.compact` yields at most one combined line (word count, completion,
	/// fandom, rating/warnings — e.g. "12,345 words · Complete · My Fandom ·
	/// Explicit"). `.expanded` yields one line per non-nil field. `.badges`
	/// yields a single word-count/completion line; fandom/rating/warnings
	/// render separately as pills, via `metadataBadges`, instead of here.
	///
	/// Empty lines are never included — an empty array collapses the row to
	/// zero height exactly like `title`/`summary` already do. Nil-vs-empty-
	/// array is respected for `ratings`/`warnings` (an absent field
	/// contributes nothing; only a present, non-empty field shows), but a
	/// *confirmed empty* array currently also contributes nothing rather than
	/// an explicit "none" label — same silent-omission tradeoff for all three
	/// modes, so this never mislabels "not available" as "confirmed none," it
	/// just doesn't yet distinguish the two visually.
	var metadataLines: [String] {
		switch tagDisplayMode {
		case .compact:
			let line = Self.compactMetadataLine(wordCountString: wordCountString, isComplete: isComplete, fandomString: fandomString, ratings: ratings, warnings: warnings)
			return line.isEmpty ? [] : [line]
		case .expanded:
			var rows: [String] = []
			if !wordCountString.isEmpty {
				rows.append(String(format: NSLocalizedString("%@ words", comment: "Word count"), wordCountString))
			}
			switch isComplete {
			case true:
				rows.append(NSLocalizedString("Complete", comment: "Completion status"))
			case false:
				rows.append(NSLocalizedString("WIP", comment: "Completion status"))
			case nil:
				break
			}
			if !fandomString.isEmpty {
				rows.append(fandomString)
			}
			if let ratings, !ratings.isEmpty {
				rows.append(ratings.joined(separator: ", "))
			}
			if let warnings, !warnings.isEmpty {
				rows.append(warnings.joined(separator: ", "))
			}
			return rows
		case .badges:
			let line = Self.wordCountCompletionLine(wordCountString: wordCountString, isComplete: isComplete)
			return line.isEmpty ? [] : [line]
		}
	}

	/// Fandom/rating/warnings/categories as individual pill badges, each
	/// tagged with the `BadgeCategory` its text came from so the cell can
	/// tint it under a non-neutral `BadgeColorPalette`. Reads `article.ratings`/
	/// `.warnings`/`.categories`/`.fandoms` directly (array-typed, one pill
	/// per element) rather than re-splitting the already-joined
	/// `fandomString`/`categoryString`, which stay as-is for `.compact`/
	/// `.expanded`. Non-empty only in `.badges` mode -- `.compact` and
	/// `.expanded` fold this same data into `metadataLines` instead.
	var metadataBadges: [(text: String, category: BadgeCategory?)] {
		guard tagDisplayMode == .badges else { return [] }
		var badges: [(text: String, category: BadgeCategory?)] = []
		if let fandoms {
			badges.append(contentsOf: fandoms.map { ($0, .fandom) })
		}
		if let ratings {
			badges.append(contentsOf: ratings.map { ($0, .rating) })
		}
		if let warnings {
			badges.append(contentsOf: warnings.map { ($0, .warning) })
		}
		if let categories {
			badges.append(contentsOf: categories.map { ($0, .category) })
		}
		return badges
	}

	init(article: Article, showFeedName: ShowFeedName, feedName: String?, byline: String?, iconImage: IconImage?, showIcon: Bool, numberOfLines: Int, iconSize: IconSize, tagDisplayMode: TagDisplayMode, searchSnippet: String? = nil, isLastOpened: Bool = false, indicatorMode: TimelineStatusIndicatorMode = AppDefaults.shared.timelineStatusIndicatorMode, showLastOpenedIndicator: Bool = AppDefaults.shared.timelineShowLastOpenedIndicator) {

		self.accountID = article.accountID
		self.articleID = article.articleID
		self.title = ArticleStringFormatter.shared.truncatedTitle(article)
		self.attributedTitle = ArticleStringFormatter.shared.attributedTruncatedTitle(article)

		if let searchSnippet, !searchSnippet.isEmpty {
			let baseColor: UIColor = self.title.isEmpty ? .label : .secondaryLabel
			let parsed = Self.parseSearchSnippet(searchSnippet, baseFont: MainTimelineDefaultCellLayout.summaryFont, baseColor: baseColor)
			self.summary = parsed.plainText
			self.attributedSummary = parsed.attributedText
		} else {
			let truncatedSummary = ArticleStringFormatter.shared.truncatedSummary(article)
			if self.title.isEmpty && truncatedSummary.isEmpty {
				self.summary = Self.noText
			} else {
				self.summary = truncatedSummary
			}
			self.attributedSummary = nil
		}

		self.dateString = ArticleStringFormatter.shared.dateString(article.logicalDatePublished)

		if let feedName = feedName {
			self.feedName = ArticleStringFormatter.shared.truncatedFeedName(feedName)
		} else {
			self.feedName = ""
		}

		if let byline = byline {
			self.byline = byline
		} else {
			self.byline = ""
		}

		self.showFeedName = showFeedName

		self.showIcon = showIcon
		self.iconImage = iconImage

		self.read = article.status.read
		self.starred = article.status.starred
		self.loved = article.status.loved
		self.isLastOpened = isLastOpened
		self.indicatorMode = indicatorMode
		self.showLastOpenedIndicator = showLastOpenedIndicator
		self.numberOfLines = numberOfLines
		self.iconSize = iconSize
		self.tagDisplayMode = tagDisplayMode
		self.readingProgress = article.status.readingProgress

		// Personalization plan item 6 ("Stats-visibility toggles"): when
		// off, every Ambrosia-derived stat field below collapses to its
		// already-established "not available" representation (empty
		// string / nil) rather than the article's real value -- this is
		// the single shared gate consumed by both this row-building path
		// and AO3PrefaceRenderer/ao3SyntheticPrefaceHTML in the reader, so
		// hiding stats here and hiding them in the preface always agree.
		let statsVisible = AppDefaults.shared.statsVisible

		if statsVisible, let wordCount = article.wordCount {
			self.wordCountString = Self.wordCountFormatter.string(from: NSNumber(value: wordCount)) ?? String(wordCount)
		} else {
			self.wordCountString = ""
		}

		if statsVisible, let fandoms = article.fandoms, !fandoms.isEmpty {
			self.fandomString = Self.truncatedJoinedList(fandoms)
		} else {
			self.fandomString = ""
		}

		// Not yet read by metadataLines/metadataBadges -- see the property
		// doc comments above. Populated now so the data is ready whenever
		// Tag Display rendering is extended to include them.
		if statsVisible, let relationships = article.relationships, !relationships.isEmpty {
			self.relationshipString = Self.truncatedJoinedList(relationships)
		} else {
			self.relationshipString = ""
		}

		if statsVisible, let characters = article.characters, !characters.isEmpty {
			self.characterString = Self.truncatedJoinedList(characters)
		} else {
			self.characterString = ""
		}

		if statsVisible, let categories = article.categories, !categories.isEmpty {
			self.categoryString = Self.truncatedJoinedList(categories)
		} else {
			self.categoryString = ""
		}

		self.isComplete = statsVisible ? article.isComplete : nil
		self.ratings = statsVisible ? article.ratings : nil
		self.warnings = statsVisible ? article.warnings : nil
		self.fandoms = statsVisible ? article.fandoms : nil
		self.categories = statsVisible ? article.categories : nil

	}

	private static func parseSearchSnippet(_ snippet: String, baseFont: UIFont, baseColor: UIColor) -> (plainText: String, attributedText: NSAttributedString) {
		let startDelimiter = ArticleSearchMatch.matchStartDelimiter
		let endDelimiter = ArticleSearchMatch.matchEndDelimiter
		let highlightFont = UIFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)

		let attributed = NSMutableAttributedString()
		var plainText = ""
		var cursor = snippet.startIndex

		while cursor < snippet.endIndex {
			if let startRange = snippet.range(of: startDelimiter, range: cursor..<snippet.endIndex) {
				let prefix = String(snippet[cursor..<startRange.lowerBound])
				if !prefix.isEmpty {
					plainText.append(prefix)
					attributed.append(NSAttributedString(string: prefix, attributes: [.font: baseFont, .foregroundColor: baseColor]))
				}
				let afterStart = startRange.upperBound
				if let endRange = snippet.range(of: endDelimiter, range: afterStart..<snippet.endIndex) {
					let highlighted = String(snippet[afterStart..<endRange.lowerBound])
					if !highlighted.isEmpty {
						plainText.append(highlighted)
						attributed.append(NSAttributedString(string: highlighted, attributes: [.font: highlightFont, .foregroundColor: UIColor.label]))
					}
					cursor = endRange.upperBound
				} else {
					let rest = String(snippet[afterStart..<snippet.endIndex])
					plainText.append(rest)
					attributed.append(NSAttributedString(string: rest, attributes: [.font: baseFont, .foregroundColor: baseColor]))
					cursor = snippet.endIndex
				}
			} else {
				let tail = String(snippet[cursor..<snippet.endIndex]).replacingOccurrences(of: endDelimiter, with: "")
				if !tail.isEmpty {
					plainText.append(tail)
					attributed.append(NSAttributedString(string: tail, attributes: [.font: baseFont, .foregroundColor: baseColor]))
				}
				cursor = snippet.endIndex
			}
		}

		return (plainText, attributed)
	}

	init() { // Empty
		self.accountID = ""
		self.articleID = ""
		self.title = ""
		self.attributedTitle = NSAttributedString()
		self.summary = ""
		self.attributedSummary = nil
		self.dateString = ""
		self.feedName = ""
		self.byline = ""
		self.showFeedName = .none
		self.showIcon = false
		self.iconImage = nil
		self.read = true
		self.starred = false
		self.loved = false
		self.isLastOpened = false
		self.indicatorMode = .single
		self.showLastOpenedIndicator = true
		self.numberOfLines = 0
		self.iconSize = .medium
		self.tagDisplayMode = .compact
		self.readingProgress = nil
		self.wordCountString = ""
		self.fandomString = ""
		self.relationshipString = ""
		self.characterString = ""
		self.categoryString = ""
		self.isComplete = nil
		self.ratings = nil
		self.warnings = nil
		self.fandoms = nil
		self.categories = nil
	}

}

// MARK: - Private

private extension MainTimelineCellData {

	static let wordCountFormatter: NumberFormatter = {
		let formatter = NumberFormatter()
		formatter.numberStyle = .decimal
		return formatter
	}()

	// Row-display truncation for fandom (and any future comma-joined tag
	// list): join with ", ", then cap at a fixed item count rather than a
	// character count, since a badge that cuts off mid-word reads as
	// broken in a way a trailing "+N more" doesn't.
	static func truncatedJoinedList(_ items: [String], maxItems: Int = 3) -> String {
		if items.count <= maxItems {
			return items.joined(separator: ", ")
		}
		let shown = items.prefix(maxItems).joined(separator: ", ")
		let remaining = items.count - maxItems
		return "\(shown) +\(remaining)"
	}

	static func metadataLineComponents(wordCountString: String, isComplete: Bool?) -> [String] {
		var parts: [String] = []
		if !wordCountString.isEmpty {
			parts.append(String(format: NSLocalizedString("%@ words", comment: "Word count"), wordCountString))
		}
		switch isComplete {
		case true:
			parts.append(NSLocalizedString("Complete", comment: "Completion status"))
		case false:
			parts.append(NSLocalizedString("WIP", comment: "Completion status"))
		case nil:
			break
		}
		return parts
	}

	/// Word count + completion only — the `.badges` mode's top line, with
	/// fandom/rating/warnings rendered separately as pills instead.
	static func wordCountCompletionLine(wordCountString: String, isComplete: Bool?) -> String {
		metadataLineComponents(wordCountString: wordCountString, isComplete: isComplete).joined(separator: " · ")
	}

	/// The `.compact` mode's single truncating line combining word count,
	/// completion, fandom, and rating/warnings.
	static func compactMetadataLine(wordCountString: String, isComplete: Bool?, fandomString: String, ratings: [String]?, warnings: [String]?) -> String {
		var parts = metadataLineComponents(wordCountString: wordCountString, isComplete: isComplete)

		if !fandomString.isEmpty {
			parts.append(fandomString)
		}

		if let ratings, !ratings.isEmpty {
			parts.append(ratings.joined(separator: ", "))
		}
		if let warnings, !warnings.isEmpty {
			parts.append(warnings.joined(separator: ", "))
		}

		return parts.joined(separator: " · ")
	}
}
