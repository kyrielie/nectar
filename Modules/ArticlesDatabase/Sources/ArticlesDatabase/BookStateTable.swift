//
//  BookStateTable.swift
//  NetNewsWire
//
//  Consolidated book-level state, one row per bookKey, replacing the former
//  BookReadStateTable / BookStarredStateTable / BookLovedStateTable (each of
//  which stored a single TEXT-enum column keyed by bookKey) plus giving
//  scrollPosition and readingProgress the same bookKey-keyed treatment those
//  three already had. All five properties genuinely describe "this book, for
//  this reader" rather than "this (feed, guid) pair," so they belong in one
//  row together rather than four near-identical single-purpose tables that
//  can drift out of sync with each other.
//
//  This table is the *primary* store for read/starred/loved/scrollPosition
//  going forward. The parallel columns on `statuses` are a fallback in two
//  cases: a row with no resolvable bookKey (see
//  ArticlesTable.bookKeysForArticleIDs' `bookKey ?? uniqueID` convention --
//  in practice nearly unreachable), and, for scrollPosition only, a
//  resolvable bookKey that has no row here yet (a position saved before
//  this table existed, for a book not since re-opened -- see
//  ArticlesTable.fetchScrollPosition). Fallback rows are ordinary `statuses`
//  rows and so are cleaned up automatically whenever a feed's
//  articles/statuses are deleted -- no special-casing needed for that.
//
//  readingProgress is the deliberate exception to "primary": this table is
//  its durable cross-feed record (written by ArticlesTable.saveReadingProgress,
//  and read in bulk by ArticlesTable.update to seed newly imported copies of
//  the same book), but the UI reads it from `statuses` through
//  ArticleStatus.readingProgress, because timeline cards bulk-load progress
//  with every ArticleStatus. A point read like scrollPosition's can be
//  bookKey-first; a bulk read cannot without joining this table into every
//  article fetch. See book-identity.md.
//
//  Because the key is bookKey (not articleID), the same book appearing in
//  more than one Ambrosia collection feed at once shares one row here: a
//  read/loved/starred toggle or a scroll position update made through any one
//  copy is immediately the state for every copy. This is deliberate -- it's
//  the same book.

// CREATE TABLE if not EXISTS bookState (bookKey TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);

import Foundation
import RSDatabase
import RSDatabaseObjC

/// A book's full state as stored in bookState. Booleans/scrollPosition default to
/// false/0 for columns a partial upsert has never touched, matching the table's own
/// column defaults -- so a row that exists only because someone set a scroll
/// position, say, correctly reports read/starred/loved as false rather than nil.
struct BookState: Sendable {
	var read: Bool
	var starred: Bool
	var loved: Bool
	var scrollPosition: Double
	var readingProgress: Double?
	var lastOpenedAt: Date?

	// Kudos-on-like (Task 6). kudosAttemptedAt nil = never attempted;
	// kudosAttemptedAuthenticated is only meaningful when kudosAttemptedAt
	// is non-nil -- see the DatabaseKey.kudosAttemptedAt doc comment.
	var kudosAttemptedAt: Date?
	var kudosAttemptedAuthenticated: Bool
}

final class BookStateTable: DatabaseTable, Sendable {
	let name = DatabaseTableName.bookState
	private let queue: DatabaseQueue

	init(queue: DatabaseQueue) {
		self.queue = queue
	}

	/// Full state for a set of bookKeys, only returning entries that have a row --
	/// a book with no prior history is simply absent from the result.
	func state(for bookKeys: Set<String>, _ database: FMDatabase) -> [String: BookState] {
		guard !bookKeys.isEmpty,
			  let filter = SQLiteIDList.clause(column: "works.bookKey", strings: bookKeys) else {
			return [:]
		}
		let sql = """
		SELECT workState.*, works.bookKey
		FROM workState
		INNER JOIN works ON works.workID = workState.workID
		WHERE \(filter.sql);
		"""
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
			return [:]
		}
		defer { resultSet.close() }

		var d = [String: BookState]()
		while resultSet.next() {
			guard let bookKey = resultSet.swiftString(forColumn: DatabaseKey.bookKey) else {
				continue
			}
			d[bookKey] = BookState(
				read: resultSet.bool(forColumn: DatabaseKey.read),
				starred: resultSet.bool(forColumn: DatabaseKey.starred),
				loved: resultSet.bool(forColumn: DatabaseKey.loved),
				scrollPosition: resultSet.double(forColumn: DatabaseKey.scrollPosition),
				readingProgress: resultSet.columnIsNull(DatabaseKey.readingProgress) ? nil : resultSet.double(forColumn: DatabaseKey.readingProgress),
				lastOpenedAt: resultSet.columnIsNull(DatabaseKey.lastOpenedAt) ? nil : resultSet.date(forColumn: DatabaseKey.lastOpenedAt),
				kudosAttemptedAt: resultSet.columnIsNull(DatabaseKey.kudosAttemptedAt) ? nil : resultSet.date(forColumn: DatabaseKey.kudosAttemptedAt),
				kudosAttemptedAuthenticated: resultSet.bool(forColumn: DatabaseKey.kudosAttemptedAuthenticated)
			)
		}
		return d
	}

	// MARK: - Read/starred/loved
	//
	// Kept as three typed setters (rather than one generic "set this column"
	// entry point taking an ArticleStatus.Key) so this module doesn't have to
	// depend on the Articles module's status-key type just to know which
	// column to touch.

	func setRead(_ flag: Bool, bookKeys: Set<String>, _ database: FMDatabase) {
		upsert(bookKeys: bookKeys, column: DatabaseKey.read, value: flag, database)
	}

	func setStarred(_ flag: Bool, bookKeys: Set<String>, _ database: FMDatabase) {
		upsert(bookKeys: bookKeys, column: DatabaseKey.starred, value: flag, database)
	}

	func setLoved(_ flag: Bool, bookKeys: Set<String>, _ database: FMDatabase) {
		upsert(bookKeys: bookKeys, column: DatabaseKey.loved, value: flag, database)
	}

	// MARK: - Scroll position / reading progress
	//
	// There is intentionally no single-key readingProgress getter here: the
	// UI never point-reads it from this table (see the file header), and
	// the only reader is the bulk `state(for:)` lookup in
	// ArticlesTable.update.

	/// nil when this bookKey has no row at all -- distinct from a row that
	/// exists and holds 0 (top of document). Callers that need to fall back
	/// to another store (see ArticlesTable.fetchScrollPosition) depend on
	/// this distinction; collapsing "no row" to 0 here would make a missing
	/// row indistinguishable from a real position of 0 and mask any
	/// fallback value the caller could otherwise use.
	func scrollPosition(for bookKey: String, _ database: FMDatabase) -> Double? {
		state(for: [bookKey], database)[bookKey]?.scrollPosition
	}

	func setScrollPosition(_ value: Double, bookKey: String, _ database: FMDatabase) {
		upsert(bookKeys: [bookKey], column: DatabaseKey.scrollPosition, value: value, database)
	}

	func setReadingProgress(_ value: Double, bookKey: String, _ database: FMDatabase) {
		upsert(bookKeys: [bookKey], column: DatabaseKey.readingProgress, value: value, database)
	}

	// MARK: - Last opened (Last Opened smart feed)

	func setLastOpenedAt(_ date: Date, bookKey: String, _ database: FMDatabase) {
		upsert(bookKeys: [bookKey], column: DatabaseKey.lastOpenedAt, value: date, database)
	}

	// MARK: - Kudos-on-like (Task 6)
	//
	// Two columns need to change together atomically (the timestamp and
	// whether the attempt was authenticated), unlike every other property
	// above, so this doesn't go through the single-column `upsert` helper
	// below -- see setKudosAttempted's own INSERT ... ON CONFLICT.

	/// nil if a kudos POST has never been attempted for this book.
	func kudosAttempt(for bookKey: String, _ database: FMDatabase) -> (attemptedAt: Date, authenticated: Bool)? {
		guard let state = state(for: [bookKey], database)[bookKey], let attemptedAt = state.kudosAttemptedAt else {
			return nil
		}
		return (attemptedAt, state.kudosAttemptedAuthenticated)
	}

	func setKudosAttempted(at date: Date, authenticated: Bool, bookKey: String, _ database: FMDatabase) {
		let now = Date()
		let workIDs = workIDs(forBookKeys: [bookKey], database)
		let targetIDs = workIDs.isEmpty ? [bookKey] : workIDs
		for workID in targetIDs {
			let ok = database.executeUpdate(
				"""
				INSERT INTO \(name) (\(DatabaseKey.workID), \(DatabaseKey.kudosAttemptedAt), \(DatabaseKey.kudosAttemptedAuthenticated), \(DatabaseKey.updatedAt))
				VALUES (?, ?, ?, ?)
				ON CONFLICT(\(DatabaseKey.workID)) DO UPDATE SET
					\(DatabaseKey.kudosAttemptedAt) = excluded.\(DatabaseKey.kudosAttemptedAt),
					\(DatabaseKey.kudosAttemptedAuthenticated) = excluded.\(DatabaseKey.kudosAttemptedAuthenticated),
					\(DatabaseKey.updatedAt) = excluded.\(DatabaseKey.updatedAt)
				""",
				withArgumentsIn: [workID, date, authenticated, now]
			)
			if !ok {
				assertionFailure("BookStateTable.setKudosAttempted failed: \(database.lastErrorMessage())")
			}
		}
	}

	private func workIDs(forBookKeys bookKeys: Set<String>, _ database: FMDatabase) -> [String] {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.bookKey, strings: bookKeys),
			  let rs = database.executeQuery("SELECT workID FROM works WHERE \(filter.sql);", withArgumentsIn: [filter.parameter]) else {
			return []
		}
		defer { rs.close() }
		var ids: [String] = []
		while rs.next() {
			if let id = rs.swiftString(forColumnIndex: 0) {
				ids.append(id)
			}
		}
		return ids
	}

	private func upsert(bookKeys: Set<String>, column: String, value: Sendable, _ database: FMDatabase) {
		guard !bookKeys.isEmpty else {
			return
		}
		let now = Date()
		let resolvedIDs = workIDs(forBookKeys: bookKeys, database)
		let targetIDs = resolvedIDs.isEmpty ? Array(bookKeys) : resolvedIDs
		for workID in targetIDs {
			let ok = database.executeUpdate(
				"INSERT INTO \(name) (\(DatabaseKey.workID), \(column), \(DatabaseKey.updatedAt)) VALUES (?, ?, ?) ON CONFLICT(\(DatabaseKey.workID)) DO UPDATE SET \(column) = excluded.\(column), \(DatabaseKey.updatedAt) = excluded.\(DatabaseKey.updatedAt)",
				withArgumentsIn: [workID, value, now]
			)
			if !ok {
				assertionFailure("BookStateTable.upsert(\(column)) failed: \(database.lastErrorMessage())")
			}
		}
	}
}
