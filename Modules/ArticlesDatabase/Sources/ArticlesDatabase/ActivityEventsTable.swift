//
//  ActivityEventsTable.swift
//  ArticlesDatabase
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC

public enum ActivityEventKind: String, Codable, Sendable, CaseIterable {
	case session
	case statusChange
	case annotation
	case shelfChange
	case search
	case `import`
}

public enum ActivityEventPayload: Codable, Sendable, Equatable {
	case session(percentStart: Double?, percentEnd: Double?, wordsRead: Int, activeSeconds: Int, title: String?, author: String?)
	case statusChange(key: String, value: Bool, title: String?, author: String?)
	case annotation(annotationID: String, action: String, excerpt: String?, hasNote: Bool, title: String?)
	case shelfChange(feedID: String, shelfName: String?, action: String, title: String?)
	case search(query: String, filterSummary: String?, resultCount: Int)
	case `import`(source: String, title: String?, author: String?)

	private enum CodingKeys: String, CodingKey {
		case type
		case percentStart, percentEnd, wordsRead, activeSeconds, title, author
		case key, value
		case annotationID, action, excerpt, hasNote
		case feedID, shelfName
		case query, filterSummary, resultCount
		case source
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let type = try container.decode(ActivityEventKind.self, forKey: .type)
		switch type {
		case .session:
			self = .session(
				percentStart: try container.decodeIfPresent(Double.self, forKey: .percentStart),
				percentEnd: try container.decodeIfPresent(Double.self, forKey: .percentEnd),
				wordsRead: try container.decodeIfPresent(Int.self, forKey: .wordsRead) ?? 0,
				activeSeconds: try container.decodeIfPresent(Int.self, forKey: .activeSeconds) ?? 0,
				title: try container.decodeIfPresent(String.self, forKey: .title),
				author: try container.decodeIfPresent(String.self, forKey: .author)
			)
		case .statusChange:
			self = .statusChange(
				key: try container.decode(String.self, forKey: .key),
				value: try container.decode(Bool.self, forKey: .value),
				title: try container.decodeIfPresent(String.self, forKey: .title),
				author: try container.decodeIfPresent(String.self, forKey: .author)
			)
		case .annotation:
			self = .annotation(
				annotationID: try container.decode(String.self, forKey: .annotationID),
				action: try container.decode(String.self, forKey: .action),
				excerpt: try container.decodeIfPresent(String.self, forKey: .excerpt),
				hasNote: try container.decodeIfPresent(Bool.self, forKey: .hasNote) ?? false,
				title: try container.decodeIfPresent(String.self, forKey: .title)
			)
		case .shelfChange:
			self = .shelfChange(
				feedID: try container.decode(String.self, forKey: .feedID),
				shelfName: try container.decodeIfPresent(String.self, forKey: .shelfName),
				action: try container.decode(String.self, forKey: .action),
				title: try container.decodeIfPresent(String.self, forKey: .title)
			)
		case .search:
			self = .search(
				query: try container.decode(String.self, forKey: .query),
				filterSummary: try container.decodeIfPresent(String.self, forKey: .filterSummary),
				resultCount: try container.decodeIfPresent(Int.self, forKey: .resultCount) ?? 0
			)
		case .import:
			self = .import(
				source: try container.decode(String.self, forKey: .source),
				title: try container.decodeIfPresent(String.self, forKey: .title),
				author: try container.decodeIfPresent(String.self, forKey: .author)
			)
		}
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		switch self {
		case .session(let percentStart, let percentEnd, let wordsRead, let activeSeconds, let title, let author):
			try container.encode(ActivityEventKind.session, forKey: .type)
			try container.encodeIfPresent(percentStart, forKey: .percentStart)
			try container.encodeIfPresent(percentEnd, forKey: .percentEnd)
			try container.encode(wordsRead, forKey: .wordsRead)
			try container.encode(activeSeconds, forKey: .activeSeconds)
			try container.encodeIfPresent(title, forKey: .title)
			try container.encodeIfPresent(author, forKey: .author)
		case .statusChange(let key, let value, let title, let author):
			try container.encode(ActivityEventKind.statusChange, forKey: .type)
			try container.encode(key, forKey: .key)
			try container.encode(value, forKey: .value)
			try container.encodeIfPresent(title, forKey: .title)
			try container.encodeIfPresent(author, forKey: .author)
		case .annotation(let annotationID, let action, let excerpt, let hasNote, let title):
			try container.encode(ActivityEventKind.annotation, forKey: .type)
			try container.encode(annotationID, forKey: .annotationID)
			try container.encode(action, forKey: .action)
			try container.encodeIfPresent(excerpt, forKey: .excerpt)
			try container.encode(hasNote, forKey: .hasNote)
			try container.encodeIfPresent(title, forKey: .title)
		case .shelfChange(let feedID, let shelfName, let action, let title):
			try container.encode(ActivityEventKind.shelfChange, forKey: .type)
			try container.encode(feedID, forKey: .feedID)
			try container.encodeIfPresent(shelfName, forKey: .shelfName)
			try container.encode(action, forKey: .action)
			try container.encodeIfPresent(title, forKey: .title)
		case .search(let query, let filterSummary, let resultCount):
			try container.encode(ActivityEventKind.search, forKey: .type)
			try container.encode(query, forKey: .query)
			try container.encodeIfPresent(filterSummary, forKey: .filterSummary)
			try container.encode(resultCount, forKey: .resultCount)
		case .import(let source, let title, let author):
			try container.encode(ActivityEventKind.import, forKey: .type)
			try container.encode(source, forKey: .source)
			try container.encodeIfPresent(title, forKey: .title)
			try container.encodeIfPresent(author, forKey: .author)
		}
	}

	public var kind: ActivityEventKind {
		switch self {
		case .session: return .session
		case .statusChange: return .statusChange
		case .annotation: return .annotation
		case .shelfChange: return .shelfChange
		case .search: return .search
		case .import: return .import
		}
	}
}

public struct ActivityEvent: Identifiable, Sendable, Equatable {
	public let eventID: String
	public let kind: ActivityEventKind
	public let workID: String?
	public let bookKey: String?
	public let occurredAt: Date
	public let endedAt: Date?
	public let payload: ActivityEventPayload?

	public var id: String { eventID }

	public init(
		eventID: String = UUID().uuidString,
		kind: ActivityEventKind,
		workID: String? = nil,
		bookKey: String? = nil,
		occurredAt: Date = Date(),
		endedAt: Date? = nil,
		payload: ActivityEventPayload? = nil
	) {
		self.eventID = eventID
		self.kind = kind
		self.workID = workID
		self.bookKey = bookKey
		self.occurredAt = occurredAt
		self.endedAt = endedAt
		self.payload = payload
	}
}

public protocol ActivityRecordingPreferencesStoring: AnyObject, Sendable {
	var isRecordingEnabled: Bool { get set }
	var isSearchRecordingEnabled: Bool { get set }
}

public final class ActivityEventsTable: Sendable {
	public static let sessionCoalesceWindow: TimeInterval = 120
	public static let recordActivityKey = "recordActivityHistory"
	public static let recordSearchKey = "recordSearchHistory"

	private final class InMemoryPreferencesStore: ActivityRecordingPreferencesStoring, @unchecked Sendable {
		private let lock = OSAllocatedUnfairLock(initialState: (recording: true, search: true))

		var isRecordingEnabled: Bool {
			get { lock.withLock { $0.recording } }
			set { lock.withLock { $0.recording = newValue } }
		}

		var isSearchRecordingEnabled: Bool {
			get { lock.withLock { $0.search } }
			set { lock.withLock { $0.search = newValue } }
		}
	}

	private static let preferencesStore = OSAllocatedUnfairLock<any ActivityRecordingPreferencesStoring>(
		initialState: InMemoryPreferencesStore()
	)

	public static func configurePreferencesStore(_ store: any ActivityRecordingPreferencesStoring) {
		preferencesStore.withLock { $0 = store }
	}

	public static var isRecordingEnabled: Bool {
		get { preferencesStore.withLock { $0.isRecordingEnabled } }
		set { preferencesStore.withLock { $0.isRecordingEnabled = newValue } }
	}

	public static var isSearchRecordingEnabled: Bool {
		get { preferencesStore.withLock { $0.isSearchRecordingEnabled } }
		set { preferencesStore.withLock { $0.isSearchRecordingEnabled = newValue } }
	}

	public init() {}

	public static func insertEvent(_ event: ActivityEvent, in database: FMDatabase) {
		let payloadJSON = encodePayload(event.payload)
		database.executeUpdate(
			"""
			INSERT OR IGNORE INTO activityEvents (eventID, kind, workID, bookKey, occurredAt, endedAt, payloadJSON)
			VALUES (?, ?, ?, ?, ?, ?, ?);
			""",
			withArgumentsIn: [
				event.eventID,
				event.kind.rawValue,
				event.workID ?? NSNull(),
				event.bookKey ?? NSNull(),
				event.occurredAt.timeIntervalSince1970,
				event.endedAt?.timeIntervalSince1970 ?? NSNull(),
				payloadJSON ?? NSNull()
			]
		)
	}

	public static func upsertOrCoalesceSession(
		workID: String,
		bookKey: String?,
		occurredAt: Date,
		endedAt: Date,
		percentStart: Double?,
		percentEnd: Double?,
		wordsReadDelta: Int,
		activeSecondsDelta: Int,
		title: String?,
		author: String?,
		in database: FMDatabase
	) {
		let cutoff = occurredAt.timeIntervalSince1970 - sessionCoalesceWindow
		if let rs = database.executeQuery(
			"""
			SELECT eventID, occurredAt, endedAt, payloadJSON
			FROM activityEvents
			WHERE kind = 'session' AND workID = ? AND COALESCE(endedAt, occurredAt) >= ?
			ORDER BY occurredAt DESC
			LIMIT 1;
			""",
			withArgumentsIn: [workID, cutoff]
		) {
			if rs.next(), let existingID = rs.string(forColumn: "eventID") {
				let existingPayload = decodePayload(rs.string(forColumn: "payloadJSON"))
				rs.close()

				var mergedWords = wordsReadDelta
				var mergedSeconds = activeSecondsDelta
				var mergedStart = percentStart
				if case .session(let oldStart, _, let oldWords, let oldSeconds, _, _) = existingPayload {
					mergedWords += oldWords
					mergedSeconds += oldSeconds
					mergedStart = oldStart ?? percentStart
				}
				let updatedPayload = ActivityEventPayload.session(
					percentStart: mergedStart,
					percentEnd: percentEnd,
					wordsRead: mergedWords,
					activeSeconds: mergedSeconds,
					title: title,
					author: author
				)
				database.executeUpdate(
					"""
					UPDATE activityEvents
					SET endedAt = ?, payloadJSON = ?
					WHERE eventID = ?;
					""",
					withArgumentsIn: [endedAt.timeIntervalSince1970, encodePayload(updatedPayload) ?? NSNull(), existingID]
				)
				return
			}
			rs.close()
		}

		let event = ActivityEvent(
			kind: .session,
			workID: workID,
			bookKey: bookKey,
			occurredAt: occurredAt,
			endedAt: endedAt,
			payload: .session(
				percentStart: percentStart,
				percentEnd: percentEnd,
				wordsRead: wordsReadDelta,
				activeSeconds: activeSecondsDelta,
				title: title,
				author: author
			)
		)
		insertEvent(event, in: database)
	}

	public static func pruneSearchEvents(keepingNewest limit: Int = 500, in database: FMDatabase) {
		database.executeUpdate(
			"""
			DELETE FROM activityEvents
			WHERE kind = 'search'
			  AND eventID NOT IN (
			    SELECT eventID FROM activityEvents
			    WHERE kind = 'search'
			    ORDER BY occurredAt DESC, eventID DESC
			    LIMIT ?
			  );
			""",
			withArgumentsIn: [limit]
		)
	}

	private static var visibleEventPredicateSQL: String {
		if TagIgnoreEvaluator.keepProtectedWorksVisible {
			return "(workID IS NULL OR workID NOT IN (SELECT articleID FROM hiddenArticles) OR EXISTS (SELECT 1 FROM workState ws WHERE ws.workID = activityEvents.workID AND (ws.starred = 1 OR ws.loved = 1 OR coalesce(ws.readingProgress, 0) > 0)) OR EXISTS (SELECT 1 FROM annotations an WHERE an.articleID = activityEvents.workID))"
		} else {
			return "(workID IS NULL OR workID NOT IN (SELECT articleID FROM hiddenArticles))"
		}
	}

	public static func fetchEvents(
		kind: ActivityEventKind? = nil,
		beforeDate: Date? = nil,
		beforeEventID: String? = nil,
		limit: Int = 50,
		in database: FMDatabase
	) -> [ActivityEvent] {
		let kindArg: Any = kind?.rawValue ?? NSNull()
		let sql: String
		let arguments: [Any]
		if let beforeDate, let beforeEventID {
			let cutoff = beforeDate.timeIntervalSince1970
			sql = """
			SELECT eventID, kind, workID, bookKey, occurredAt, endedAt, payloadJSON
			FROM activityEvents
			WHERE (? IS NULL OR kind = ?)
			  AND (occurredAt < ? OR (occurredAt = ? AND eventID < ?))
			  AND \(visibleEventPredicateSQL)
			ORDER BY occurredAt DESC, eventID DESC
			LIMIT ?;
			"""
			arguments = [kindArg, kindArg, cutoff, cutoff, beforeEventID, limit]
		} else {
			let cutoff = (beforeDate ?? Date.distantFuture).timeIntervalSince1970
			sql = """
			SELECT eventID, kind, workID, bookKey, occurredAt, endedAt, payloadJSON
			FROM activityEvents
			WHERE (? IS NULL OR kind = ?)
			  AND occurredAt < ?
			  AND \(visibleEventPredicateSQL)
			ORDER BY occurredAt DESC, eventID DESC
			LIMIT ?;
			"""
			arguments = [kindArg, kindArg, cutoff, limit]
		}
		guard let rs = database.executeQuery(sql, withArgumentsIn: arguments) else {
			return []
		}
		defer { rs.close() }
		return parseEvents(from: rs)
	}

	public static func fetchEvents(
		workID: String,
		bookKey: String?,
		limit: Int = 50,
		in database: FMDatabase
	) -> [ActivityEvent] {
		let sql = """
		SELECT eventID, kind, workID, bookKey, occurredAt, endedAt, payloadJSON
		FROM activityEvents
		WHERE (workID = ? OR (? IS NOT NULL AND bookKey = ?))
		  AND \(visibleEventPredicateSQL)
		ORDER BY occurredAt DESC, eventID DESC
		LIMIT ?;
		"""
		let bookKeyArg: Any = bookKey ?? NSNull()
		guard let rs = database.executeQuery(sql, withArgumentsIn: [workID, bookKeyArg, bookKeyArg, limit]) else {
			return []
		}
		defer { rs.close() }
		return parseEvents(from: rs)
	}

	public static func clearSearchHistory(in database: FMDatabase) {
		database.executeUpdate("DELETE FROM activityEvents WHERE kind = 'search';", withArgumentsIn: [])
	}

	public static func clearEventsOlderThan(_ date: Date, in database: FMDatabase) {
		database.executeUpdate("DELETE FROM activityEvents WHERE occurredAt < ?;", withArgumentsIn: [date.timeIntervalSince1970])
	}

	public static func clearAllEvents(in database: FMDatabase) {
		database.executeUpdate("DELETE FROM activityEvents;", withArgumentsIn: [])
	}

	public static func countInvalidTimestamps(in database: FMDatabase) -> Int {
		guard let rs = database.executeQuery(
			"SELECT COUNT(*) AS cnt FROM activityEvents WHERE occurredAt <= 0 OR (endedAt IS NOT NULL AND endedAt < occurredAt);",
			withArgumentsIn: []
		) else {
			return 0
		}
		defer { rs.close() }
		return rs.next() ? Int(rs.int(forColumn: "cnt")) : 0
	}

	private static func parseEvents(from rs: FMResultSet) -> [ActivityEvent] {
		var events: [ActivityEvent] = []
		while rs.next() {
			guard let eventID = rs.string(forColumn: "eventID"),
				  let kindRaw = rs.string(forColumn: "kind"),
				  let kind = ActivityEventKind(rawValue: kindRaw) else {
				continue
			}
			let workID = rs.string(forColumn: "workID")
			let bookKey = rs.string(forColumn: "bookKey")
			let occurredAt = Date(timeIntervalSince1970: rs.double(forColumn: "occurredAt"))
			let endedAt: Date? = rs.columnIsNull("endedAt") ? nil : Date(timeIntervalSince1970: rs.double(forColumn: "endedAt"))
			let payload = decodePayload(rs.string(forColumn: "payloadJSON"))
			events.append(ActivityEvent(
				eventID: eventID,
				kind: kind,
				workID: workID,
				bookKey: bookKey,
				occurredAt: occurredAt,
				endedAt: endedAt,
				payload: payload
			))
		}
		return events
	}

	private static func encodePayload(_ payload: ActivityEventPayload?) -> String? {
		guard let payload else { return nil }
		guard let data = try? JSONEncoder().encode(payload) else { return nil }
		return String(data: data, encoding: .utf8)
	}

	private static func decodePayload(_ json: String?) -> ActivityEventPayload? {
		guard let json, let data = json.data(using: .utf8) else { return nil }
		return try? JSONDecoder().decode(ActivityEventPayload.self, from: data)
	}
}
