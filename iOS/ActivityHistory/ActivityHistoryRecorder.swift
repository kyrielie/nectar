//
//  ActivityHistoryRecorder.swift
//  NetNewsWire-iOS
//

import Foundation
import Articles
import ArticlesDatabase
import Account
import RSDatabase

enum ActivityHistoryRecorder {
	static func recordSession(
		workID: String,
		bookKey: String?,
		occurredAt: Date,
		endedAt: Date,
		percentStart: Double?,
		percentEnd: Double?,
		wordsReadDelta: Int,
		activeSecondsDelta: Int,
		title: String?,
		author: String?
	) {
		guard ActivityEventsTable.isRecordingEnabled else { return }
		guard activeSecondsDelta > 0 || wordsReadDelta > 0 else { return }
		enqueue { db in
			ActivityEventsTable.upsertOrCoalesceSession(
				workID: workID,
				bookKey: bookKey,
				occurredAt: occurredAt,
				endedAt: endedAt,
				percentStart: percentStart,
				percentEnd: percentEnd,
				wordsReadDelta: wordsReadDelta,
				activeSecondsDelta: activeSecondsDelta,
				title: title,
				author: author,
				in: db
			)
		}
	}

	static func recordAnnotation(
		annotationID: String,
		workID: String?,
		bookKey: String?,
		action: String,
		excerpt: String?,
		hasNote: Bool,
		title: String?
	) {
		guard ActivityEventsTable.isRecordingEnabled else { return }
		let event = ActivityEvent(
			kind: .annotation,
			workID: workID,
			bookKey: bookKey,
			payload: .annotation(annotationID: annotationID, action: action, excerpt: excerpt, hasNote: hasNote, title: title)
		)
		enqueue { db in
			ActivityEventsTable.insertEvent(event, in: db)
		}
	}

	static func recordShelfChange(
		feedID: String,
		shelfName: String?,
		workID: String,
		bookKey: String?,
		action: String,
		title: String?
	) {
		guard ActivityEventsTable.isRecordingEnabled else { return }
		let event = ActivityEvent(
			kind: .shelfChange,
			workID: workID,
			bookKey: bookKey,
			payload: .shelfChange(feedID: feedID, shelfName: shelfName, action: action, title: title)
		)
		enqueue { db in
			ActivityEventsTable.insertEvent(event, in: db)
		}
	}

	static func recordSearch(query: String, filterSummary: String?, resultCount: Int) {
		guard ActivityEventsTable.isRecordingEnabled, ActivityEventsTable.isSearchRecordingEnabled else { return }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty || (filterSummary != nil && !(filterSummary?.isEmpty ?? true)) else { return }
		let event = ActivityEvent(
			kind: .search,
			payload: .search(query: trimmed, filterSummary: filterSummary, resultCount: resultCount)
		)
		enqueue { db in
			ActivityEventsTable.insertEvent(event, in: db)
			ActivityEventsTable.pruneSearchEvents(keepingNewest: 500, in: db)
		}
	}

	static func recordImport(source: String, workID: String?, bookKey: String?, title: String?, author: String?) {
		guard ActivityEventsTable.isRecordingEnabled else { return }
		let event = ActivityEvent(
			kind: .import,
			workID: workID,
			bookKey: bookKey,
			payload: .import(source: source, title: title, author: author)
		)
		enqueue { db in
			ActivityEventsTable.insertEvent(event, in: db)
		}
	}

	private static func enqueue(_ work: @escaping @Sendable (FMDatabase) -> Void) {
		guard let account = AccountManager.shared.defaultAccount else { return }
		Task.detached(priority: .utility) {
			account.database.runInTransaction { result in
				if case .success(let db) = result {
					work(db)
				}
			}
		}
	}
}
