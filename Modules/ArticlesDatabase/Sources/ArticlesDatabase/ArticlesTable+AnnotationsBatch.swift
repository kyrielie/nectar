//
//  ArticlesTable+AnnotationsBatch.swift
//  ArticlesDatabase
//
//  Batched annotation re-anchoring and orphan marking executed inside a
//  single SQLite transaction.
//

import Foundation
import Articles
import RSDatabase

extension ArticlesTable {

	func reanchorAnnotationsBatchAsync(
		_ updates: [AnnotationReanchorUpdate],
		orphanedIDs: [String],
		orphanedAt: Date,
		_ completion: DatabaseCompletionBlock?
	) {
		guard !updates.isEmpty || !orphanedIDs.isEmpty else {
			DispatchQueue.main.async {
				completion?()
			}
			return
		}
		queue.runInTransaction { database in
			let now = Date()
			for update in updates {
				self.annotationsTable.reanchor(
					annotationID: update.annotationID,
					startOffset: update.startOffset,
					endOffset: update.endOffset,
					quoteExact: update.quoteExact,
					quotePrefix: update.quotePrefix,
					quoteSuffix: update.quoteSuffix,
					chapterTitle: update.chapterTitle,
					at: now,
					database
				)
			}
			for orphanedID in orphanedIDs {
				self.annotationsTable.markOrphaned(annotationID: orphanedID, at: orphanedAt, database)
			}
			DispatchQueue.main.async {
				completion?()
			}
		}
	}
}
