//
//  WidgetSnapshotBuilder.swift
//  Nectar
//
//  Pure deterministic assembly for widget snapshot slices (currently reading,
//  discovery/read-later pool, sentence candidate articles, freeform tags, and
//  anniversary buckets), separated from WidgetSnapshotWriter's async Account
//  queries, WidgetCenter reloads, and file I/O.
//

import Articles
import Foundation

struct WidgetSnapshotInputs {
	let lastOpenedArticles: [Article]
	let poolArticles: [Article]
	let extraHighlightArticles: [Article]
	let hiddenArticleIDs: Set<String>
	let ignoredFreeformTags: Set<String>
	let excludedUniqueIDs: Set<String>
	let excludedFeedIDs: Set<String>
	let ratingCeiling: WidgetRatingCeiling
	let rotationCadence: WidgetRotationCadence
	let manualRefreshNonce: Int
	let tagMode: WidgetTagMode
	let tagMaxWorkCount: Int
	let onThisDayOnly: Bool
	let now: Date
	let calendar: Calendar
}

struct WidgetSnapshotCoreResult {
	let currentlyReading: [WidgetWorkItem]
	let readLaterPool: [WidgetWorkItem]
	let sentenceArticles: [Article]
	let freeformTags: [WidgetTagItem]
	let anniversaryWorksByMonthDay: [String: [WidgetWorkItem]]
	let poolSeed: Int
}

enum WidgetSnapshotBuilder {

	static func assemble(_ inputs: WidgetSnapshotInputs) -> WidgetSnapshotCoreResult {
		let isVisible: (Article) -> Bool = { article in
			!inputs.hiddenArticleIDs.contains(article.articleID)
				&& !inputs.excludedUniqueIDs.contains(article.uniqueID)
				&& !inputs.excludedFeedIDs.contains(article.feedID)
		}

		// Currently reading: in-progress works (0 < progress < 0.99), rating- and blocklist-filtered
		let visibleLastOpened = inputs.lastOpenedArticles.filter(isVisible)
		let currentlyReading = Array(
			visibleLastOpened
				.filter { article in
					let progress = article.status.readingProgress ?? 0
					return progress > 0.0 && progress < 0.99 && WidgetSnapshotWriter.allows(article: article, ceiling: inputs.ratingCeiling)
				}
				.sorted { ($0.status.lastOpenedAt ?? .distantPast) > ($1.status.lastOpenedAt ?? .distantPast) }
				.prefix(6)
				.map { WidgetSnapshotWriter.makeWorkItem(from: $0, ignoredFreeformTags: inputs.ignoredFreeformTags) }
		)

		// Discovery / Read Later pool (rating- and blocklist-filtered, deterministically sampled & author-diversified)
		let eligiblePool = inputs.poolArticles
			.filter { isVisible($0) && WidgetSnapshotWriter.allows(article: $0, ceiling: inputs.ratingCeiling) }
			.sorted { ($0.dateModified ?? $0.datePublished ?? .distantPast) > ($1.dateModified ?? $1.datePublished ?? .distantPast) }
		let basePoolSeed = inputs.rotationCadence == .manualOnly
			? 0
			: WidgetSelectionMath.dailySeed(for: inputs.now, calendar: inputs.calendar)
		let poolSeed = basePoolSeed &+ (inputs.manualRefreshNonce &* 7_919)
		let sampledPool = WidgetSelectionMath.deterministicSample(
			items: eligiblePool,
			limit: 240,
			seed: poolSeed
		) { $0.articleID }
		let candidateWorkItems = sampledPool.map { WidgetSnapshotWriter.makeWorkItem(from: $0, ignoredFreeformTags: inputs.ignoredFreeformTags) }
		let readLaterPool = WidgetSnapshotWriter.diversifyByAuthor(candidateWorkItems, limit: 60, maxPerAuthor: 2) { $0.author }

		let combinedArticles = WidgetSnapshotWriter.deduplicatedArticles(eligiblePool + visibleLastOpened)
		let sentenceArticles = WidgetSnapshotWriter.deduplicatedArticles(
			combinedArticles + inputs.extraHighlightArticles.filter(isVisible)
		)

		// Freeform tags (excludes blacklisted freeform tags and hidden works)
		let freeformTags = WidgetSnapshotWriter.buildFreeformTags(
			from: combinedArticles,
			mode: inputs.tagMode,
			maxWorks: inputs.tagMaxWorkCount,
			ignoredFreeformTags: inputs.ignoredFreeformTags
		)

		// Anniversaries ("On This Day" - only populated when toggle is enabled)
		let anniversaries: [String: [WidgetWorkItem]] = inputs.onThisDayOnly
			? WidgetSnapshotWriter.buildAnniversaryWorks(from: eligiblePool, now: inputs.now, calendar: inputs.calendar, ignoredFreeformTags: inputs.ignoredFreeformTags)
			: [:]

		return WidgetSnapshotCoreResult(
			currentlyReading: currentlyReading,
			readLaterPool: readLaterPool,
			sentenceArticles: sentenceArticles,
			freeformTags: freeformTags,
			anniversaryWorksByMonthDay: anniversaries,
			poolSeed: poolSeed
		)
	}
}
