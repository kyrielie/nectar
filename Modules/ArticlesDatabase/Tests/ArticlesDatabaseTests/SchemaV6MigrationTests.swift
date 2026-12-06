//
//  SchemaV6MigrationTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
@testable import ArticlesDatabase
import Articles
import RSDatabase
import RSDatabaseObjC

@Suite("SchemaV6Migration")
struct SchemaV6MigrationTests {

	@Test("v5 database with duplicate ao3-work rows, split content/stats, diverged state, annotations, and colliding RSS uniqueIDs migrates losslessly to v6")
	func v5ToV6Migration() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SchemaV6Migration-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { db in
			let v5SQL = """
			CREATE TABLE articles (articleID TEXT NOT NULL PRIMARY KEY, feedID TEXT NOT NULL, uniqueID TEXT NOT NULL, title TEXT, contentHTML BLOB, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL, bookKey TEXT, pendingUpdateContentHTML BLOB, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);
			CREATE TABLE statuses (articleID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOLEAN NOT NULL DEFAULT 0, dateArrived DATE NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE);
			CREATE TABLE bookState (bookKey TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);
			CREATE TABLE annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);
			CREATE TABLE tags (tagID INTEGER PRIMARY KEY AUTOINCREMENT, category TEXT NOT NULL, name TEXT NOT NULL, normalizedName TEXT);
			CREATE TABLE article_tags (articleID TEXT NOT NULL, tagID INTEGER NOT NULL, PRIMARY KEY (articleID, tagID));
			CREATE TABLE ignoreRules (ruleID INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, createdAt DATE NOT NULL);
			CREATE TABLE allowlistRules (ruleID INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, createdAt DATE NOT NULL);
			CREATE TABLE hiddenArticles (articleID TEXT NOT NULL, ruleID INTEGER NOT NULL, PRIMARY KEY (articleID, ruleID));
			CREATE VIRTUAL TABLE search USING fts5(title, body);

			INSERT INTO articles (articleID, feedID, uniqueID, title, contentHTML, kudosCount, isAmbrosiaItem, bookKey) VALUES ('old-1', 'shelf-a', 'u1', 'Work Title', X'48656C6C6F', NULL, 0, 'ao3-work:100');
			INSERT INTO articles (articleID, feedID, uniqueID, title, contentHTML, kudosCount, isAmbrosiaItem, bookKey) VALUES ('old-2', 'shelf-b', 'u1', 'Work Title', NULL, 42, 0, 'ao3-work:100');
			INSERT INTO articles (articleID, feedID, uniqueID, title, isAmbrosiaItem, bookKey) VALUES ('rss-1', 'rss-feed-1', '1', 'RSS One', 0, '1');
			INSERT INTO articles (articleID, feedID, uniqueID, title, isAmbrosiaItem, bookKey) VALUES ('rss-2', 'rss-feed-2', '1', 'RSS Two', 0, '1');

			INSERT INTO statuses (articleID, read, starred, loved, dateArrived, scrollPosition, readingProgress) VALUES ('old-1', 0, 1, 0, 1000, 0.25, 0.5);
			INSERT INTO statuses (articleID, read, starred, loved, dateArrived, scrollPosition, readingProgress) VALUES ('old-2', 1, 0, 1, 2000, 0.75, 0.8);
			INSERT INTO bookState (bookKey, read, starred, loved, scrollPosition, readingProgress, updatedAt, kudosAttemptedAt, kudosAttemptedAuthenticated) VALUES ('ao3-work:100', 1, 1, 1, 0.9, 0.95, 3000, 2500, 1);

			INSERT INTO annotations (annotationID, articleID, bookKey, quoteExact, startOffset, endOffset, createdAt, updatedAt) VALUES ('ann-1', 'old-1', NULL, 'hello', 0, 5, 1000, 1000);
			"""
			db.executeStatements(v5SQL)
			db.setUserVersion(5)
		}

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		_ = articlesDB

		let verifyQueue = DatabaseQueue(databasePath: dbPath)
		verifyQueue.runInDatabaseSync { db in
			#expect(db.userVersion() == 6)

			if let rs = db.executeQuery("SELECT count(*) FROM works;", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 3)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT kudosCount, contentHTML FROM works WHERE workID = 'ao3-work:100';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 42)
				#expect(rs.data(forColumnIndex: 1) != nil)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT count(*) FROM shelfMemberships WHERE workID = 'ao3-work:100';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 2)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT read, starred, loved, kudosAttemptedAuthenticated FROM workState WHERE workID = 'ao3-work:100';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.bool(forColumnIndex: 0) == true)
				#expect(rs.bool(forColumnIndex: 1) == true)
				#expect(rs.bool(forColumnIndex: 2) == true)
				#expect(rs.bool(forColumnIndex: 3) == true)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT articleID, bookKey FROM annotations WHERE annotationID = 'ann-1';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.string(forColumnIndex: 0) == "ao3-work:100")
				#expect(rs.string(forColumnIndex: 1) == "ao3-work:100")
				rs.close()
			}
		}
	}
}
