//
//  ActivityHistoryRecorder.swift
//  NetNewsWire-iOS
//

import Foundation
import Articles
import ArticlesDatabase
import Account

@MainActor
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
		guard !workID.contains(GuideSampleWork.uniqueID) else { return }
		guard activeSecondsDelta > 0 || wordsReadDelta > 0 else { return }
		let account = AccountManager.shared.defaultAccount
		account.activityHistory.upsertOrCoalesceSessionEvent(
			workID: workID,
			bookKey: bookKey,
			occurredAt: occurredAt,
			endedAt: endedAt,
			percentStart: percentStart,
			percentEnd: percentEnd,
			wordsReadDelta: wordsReadDelta,
			activeSecondsDelta: activeSecondsDelta,
			title: title,
			author: author
		)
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
		if let workID, workID.contains(GuideSampleWork.uniqueID) { return }
		let account = AccountManager.shared.defaultAccount
		let event = ActivityEvent(
			kind: .annotation,
			workID: workID,
			bookKey: bookKey,
			payload: .annotation(annotationID: annotationID, action: action, excerpt: excerpt, hasNote: hasNote, title: title)
		)
		account.activityHistory.insertActivityEvent(event)
	}

	static func recordSearch(query: String, filterSummary: String?, resultCount: Int) {
		guard ActivityEventsTable.isRecordingEnabled, ActivityEventsTable.isSearchRecordingEnabled else { return }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty || (filterSummary != nil && !(filterSummary?.isEmpty ?? true)) else { return }
		let account = AccountManager.shared.defaultAccount
		let event = ActivityEvent(
			kind: .search,
			payload: .search(query: trimmed, filterSummary: filterSummary, resultCount: resultCount)
		)
		account.activityHistory.insertSearchEvent(event, keepingNewest: 500)
	}

	static func recordImport(source: String, workID: String?, bookKey: String?, title: String?, author: String?) {
		guard ActivityEventsTable.isRecordingEnabled else { return }
		if let workID, workID.contains(GuideSampleWork.uniqueID) { return }
		let account = AccountManager.shared.defaultAccount
		let event = ActivityEvent(
			kind: .import,
			workID: workID,
			bookKey: bookKey,
			payload: .import(source: source, title: title, author: author)
		)
		account.activityHistory.insertActivityEvent(event)
	}
}

final class UserDefaultsActivityRecordingPreferencesStore: ActivityRecordingPreferencesStoring, @unchecked Sendable {
	private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	var isRecordingEnabled: Bool {
		get { defaults.object(forKey: ActivityEventsTable.recordActivityKey) as? Bool ?? true }
		set { defaults.set(newValue, forKey: ActivityEventsTable.recordActivityKey) }
	}

	var isSearchRecordingEnabled: Bool {
		get { defaults.object(forKey: ActivityEventsTable.recordSearchKey) as? Bool ?? true }
		set { defaults.set(newValue, forKey: ActivityEventsTable.recordSearchKey) }
	}
}
