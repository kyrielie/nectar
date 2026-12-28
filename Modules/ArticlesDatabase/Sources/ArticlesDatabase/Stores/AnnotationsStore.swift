//
//  AnnotationsStore.swift
//  ArticlesDatabase
//
//  Scoped domain store for article highlights, notes, and text-edit annotations.
//

import Foundation
import os
import Articles

@MainActor
public protocol AnnotationsStoring: Sendable {
	func saveAnnotation(_ annotation: Annotation) async
	func deleteAnnotation(annotationID: String) async
	func updateAnnotationNote(annotationID: String, note: String?) async
	func updateAnnotationColor(annotationID: String, color: Annotation.Color) async
	func markAnnotationOrphaned(annotationID: String, at date: Date) async
	func reanchorAnnotation(
		annotationID: String,
		startOffset: Int,
		endOffset: Int,
		quoteExact: String,
		quotePrefix: String,
		quoteSuffix: String,
		chapterTitle: String?
	) async
	func reanchorAnnotations(
		_ updates: [AnnotationReanchorUpdate],
		orphanedIDs: [String],
		orphanedAt: Date
	) async
	func setAnnotationEditFields(
		annotationID: String,
		hasHighlight: Bool,
		originalText: String?,
		replacementText: String?
	) async
	func fetchAnnotations(articleID: String) async -> [Annotation]
	func fetchAnnotations(bookKey: String) async -> [Annotation]
	func fetchAllAnnotations() async -> [Annotation]
}

public extension AnnotationsStoring {

	func reanchorAnnotations(
		_ updates: [AnnotationReanchorUpdate],
		orphanedIDs: [String] = [],
		orphanedAt: Date = Date()
	) async {
		await reanchorAnnotations(updates, orphanedIDs: orphanedIDs, orphanedAt: orphanedAt)
	}
}

@MainActor
public final class AnnotationsStore: AnnotationsStoring {

	private let articlesTable: ArticlesTable
	private let accountID: String

	init(articlesTable: ArticlesTable, accountID: String) {
		self.articlesTable = articlesTable
		self.accountID = accountID
	}

	public func saveAnnotation(_ annotation: Annotation) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.saveAnnotationAsync(annotation) {
				continuation.resume()
			}
		}
	}

	public func deleteAnnotation(annotationID: String) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.deleteAnnotationAsync(annotationID: annotationID) {
				continuation.resume()
			}
		}
	}

	public func updateAnnotationNote(annotationID: String, note: String?) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.updateAnnotationNoteAsync(annotationID: annotationID, note: note) {
				continuation.resume()
			}
		}
	}

	public func updateAnnotationColor(annotationID: String, color: Annotation.Color) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.updateAnnotationColorAsync(annotationID: annotationID, color: color) {
				continuation.resume()
			}
		}
	}

	public func markAnnotationOrphaned(annotationID: String, at date: Date) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.markAnnotationOrphanedAsync(annotationID: annotationID, at: date) {
				continuation.resume()
			}
		}
	}

	public func reanchorAnnotation(
		annotationID: String,
		startOffset: Int,
		endOffset: Int,
		quoteExact: String,
		quotePrefix: String,
		quoteSuffix: String,
		chapterTitle: String?
	) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.reanchorAnnotationAsync(
				annotationID: annotationID,
				startOffset: startOffset,
				endOffset: endOffset,
				quoteExact: quoteExact,
				quotePrefix: quotePrefix,
				quoteSuffix: quoteSuffix,
				chapterTitle: chapterTitle
			) {
				continuation.resume()
			}
		}
	}

	public func reanchorAnnotations(
		_ updates: [AnnotationReanchorUpdate],
		orphanedIDs: [String] = [],
		orphanedAt: Date = Date()
	) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.reanchorAnnotationsBatchAsync(updates, orphanedIDs: orphanedIDs, orphanedAt: orphanedAt) {
				continuation.resume()
			}
		}
	}

	public func setAnnotationEditFields(
		annotationID: String,
		hasHighlight: Bool,
		originalText: String?,
		replacementText: String?
	) async {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.setAnnotationEditFieldsAsync(
				annotationID: annotationID,
				hasHighlight: hasHighlight,
				originalText: originalText,
				replacementText: replacementText
			) {
				continuation.resume()
			}
		}
	}

	public func fetchAnnotations(articleID: String) async -> [Annotation] {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAnnotationsAsync(articleID: articleID) { annotations in
				continuation.resume(returning: annotations)
			}
		}
	}

	public func fetchAnnotations(bookKey: String) async -> [Annotation] {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAnnotationsAsync(bookKey: bookKey) { annotations in
				continuation.resume(returning: annotations)
			}
		}
	}

	public func fetchAllAnnotations() async -> [Annotation] {
		ArticlesDatabase.logger.debug("AnnotationsStore: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAllAnnotationsAsync { annotations in
				continuation.resume(returning: annotations)
			}
		}
	}
}

public extension ArticlesDatabase {
	/// Scoped facade for highlights, notes, and text-edit annotations.
	var annotations: AnnotationsStore {
		AnnotationsStore(articlesTable: articlesTable, accountID: accountID)
	}
}
