//
//  AO3ImportedWorkParsedItem.swift
//  AO3Kit
//
//  Shared builder converting `AO3LightweightMetadata` into a `ParsedItem`
//  for both `AO3ImportMetadataQueue.applyMetadata` and `Account.importAO3Items`.
//

import Foundation
import Articles
import RSParser

public enum AO3ImportedWorkParsedItem {

	public static func build(
		workID: String,
		metadata: AO3LightweightMetadata,
		existing: Article?,
		syncServiceID: String?,
		uniqueID: String,
		feedURL: String,
		url: String,
		externalURL: String?,
		fallbackTitle: String? = nil
	) -> ParsedItem {
		let authors: Set<ParsedAuthor>?
		if !metadata.authors.isEmpty {
			authors = metadata.authors
		} else if let existingAuthors = existing?.authors {
			authors = Set(existingAuthors.map {
				ParsedAuthor(name: $0.name, url: $0.url, avatarURL: $0.avatarURL, emailAddress: $0.emailAddress)
			})
		} else {
			authors = nil
		}

		let additionalTags: Set<String>?
		if !metadata.additionalTags.isEmpty {
			additionalTags = Set(metadata.additionalTags)
		} else if let existingTags = existing?.additionalTags {
			additionalTags = Set(existingTags)
		} else {
			additionalTags = nil
		}

		let series: [ParsedSeriesEntry]?
		if !metadata.seriesEntries.isEmpty {
			series = metadata.seriesEntries.map(\.entry)
		} else if let existingSeries = existing?.series {
			series = existingSeries.map {
				ParsedSeriesEntry(name: $0.name, index: $0.index, ao3ID: $0.ao3ID, previousWorkURL: $0.previousWorkURL, nextWorkURL: $0.nextWorkURL)
			}
		} else {
			series = nil
		}

		let collections: [ParsedCollectionEntry]?
		if let parsedCollections = metadata.collections {
			collections = parsedCollections
		} else if let existingCollections = existing?.collections {
			collections = existingCollections.map { ParsedCollectionEntry(name: $0.name, slug: $0.slug) }
		} else {
			collections = nil
		}

		return ParsedItem(
			syncServiceID: syncServiceID,
			uniqueID: uniqueID,
			feedURL: feedURL,
			url: url,
			externalURL: externalURL,
			title: metadata.title ?? existing?.title ?? fallbackTitle,
			language: nil,
			contentHTML: nil, // Full chapter text is NEVER scraped or stored in batch import
			contentText: nil,
			markdown: nil,
			summary: metadata.summary ?? existing?.summary,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: metadata.datePublished ?? existing?.datePublished,
			dateModified: metadata.dateModified ?? existing?.dateModified,
			authors: authors,
			tags: additionalTags,
			attachments: nil,
			isAmbrosiaItem: existing?.isAmbrosiaItem ?? false,
			wordCount: metadata.wordCount ?? existing?.wordCount,
			chapterCurrent: metadata.chapterCurrent ?? existing?.chapterCurrent,
			chapterTotal: metadata.chapterTotal ?? existing?.chapterTotal,
			isComplete: metadata.isComplete ?? existing?.isComplete,
			fandoms: metadata.fandoms.isEmpty ? existing?.fandoms : metadata.fandoms,
			relationships: metadata.relationships.isEmpty ? existing?.relationships : metadata.relationships,
			characters: metadata.characters.isEmpty ? existing?.characters : metadata.characters,
			ratings: metadata.ratings.isEmpty ? existing?.ratings : metadata.ratings,
			warnings: metadata.warnings.isEmpty ? existing?.warnings : metadata.warnings,
			categories: metadata.categories.isEmpty ? existing?.categories : metadata.categories,
			series: series,
			commentCount: metadata.commentCount ?? existing?.commentCount,
			kudosCount: metadata.kudosCount ?? existing?.kudosCount,
			bookmarkCount: metadata.bookmarkCount ?? existing?.bookmarkCount,
			hitCount: metadata.hitCount ?? existing?.hitCount,
			isRestricted: metadata.isRestricted ?? existing?.isRestricted,
			ao3Language: metadata.language ?? existing?.language,
			collections: collections,
			lastPrefaceFetchDate: Date(),
			ao3WorkID: workID,
			isAnthology: nil,
			ao3SeriesID: nil
		)
	}
}
