//
//  ActivityHistoryStore.swift
//  ArticlesDatabase
//
//  Scoped domain store for reading, search, status, annotation, shelf, and
//  import activity events backed by ActivityEventsTable.
//

import Foundation
import Articles
import RSDatabase

@MainActor
public protocol ActivityHistoryStoring: Sendable {
	func insertActivityEvent(_ event: ActivityEvent)
	func insertSearchEvent(_ event: ActivityEvent, keepingNewest limit: Int)
	func upsertOrCoalesceSessionEvent(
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
	)
	func fetchActivityEventsAsync(
		kind: ActivityEventKind?,
		beforeDate: Date?,
		beforeEventID: String?,
		limit: Int
	) async -> [ActivityEvent]
	func clearSearchHistory()
	func clearActivityEventsOlderThan(_ date: Date)
	func clearAllActivityEvents()
}

public extension ActivityHistoryStoring {

	func insertSearchEvent(_ event: ActivityEvent, keepingNewest limit: Int = 500) {
		insertSearchEvent(event, keepingNewest: limit)
	}

	func fetchActivityEventsAsync(
		kind: ActivityEventKind? = nil,
		beforeDate: Date? = nil,
		beforeEventID: String? = nil,
		limit: Int = 50
	) async -> [ActivityEvent] {
		await fetchActivityEventsAsync(kind: kind, beforeDate: beforeDate, beforeEventID: beforeEventID, limit: limit)
	}
}

@MainActor
public final class ActivityHistoryStore: ActivityHistoryStoring {

	private let queue: DatabaseQueue

	init(queue: DatabaseQueue) {
		self.queue = queue
	}

	public func insertActivityEvent(_ event: ActivityEvent) {
		queue.runInTransaction { database in
			ActivityEventsTable.insertEvent(event, in: database)
		}
	}

	public func insertSearchEvent(_ event: ActivityEvent, keepingNewest limit: Int = 500) {
		queue.runInTransaction { database in
			ActivityEventsTable.insertEvent(event, in: database)
			ActivityEventsTable.pruneSearchEvents(keepingNewest: limit, in: database)
		}
	}

	public func upsertOrCoalesceSessionEvent(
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
		queue.runInTransaction { database in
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
				in: database
			)
		}
	}

	public func fetchActivityEventsAsync(
		kind: ActivityEventKind? = nil,
		beforeDate: Date? = nil,
		beforeEventID: String? = nil,
		limit: Int = 50
	) async -> [ActivityEvent] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let events = ActivityEventsTable.fetchEvents(
					kind: kind,
					beforeDate: beforeDate,
					beforeEventID: beforeEventID,
					limit: limit,
					in: database
				)
				continuation.resume(returning: events)
			}
		}
	}

	public func clearSearchHistory() {
		queue.runInTransaction { database in
			ActivityEventsTable.clearSearchHistory(in: database)
		}
	}

	public func clearActivityEventsOlderThan(_ date: Date) {
		queue.runInTransaction { database in
			ActivityEventsTable.clearEventsOlderThan(date, in: database)
		}
	}

	public func clearAllActivityEvents() {
		queue.runInTransaction { database in
			ActivityEventsTable.clearAllEvents(in: database)
		}
	}
}

public extension ArticlesDatabase {
	/// Scoped facade for per-account activity history persistence.
	var activityHistory: ActivityHistoryStore {
		ActivityHistoryStore(queue: queue)
	}
}
