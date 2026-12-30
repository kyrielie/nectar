//
//  SmartAddImportCoordinator.swift
//  Nectar
//
//  Coordinates serial live-shelf subscriptions from SmartAddSheetView,
//  respecting AO3 rate limits and sign-in requirements.
//

import Foundation
import Account
import ActivityLog
import AO3Kit
import ErrorLog

@MainActor
final class SmartAddImportCoordinator {

	enum LiveShelfOutcome: Equatable {
		case pending
		case subscribed(Feed)
		case needsVerification(URL, Feed)
		case pausedForRateLimit(Date)
		case requiresSignIn
		case failed(String)

		nonisolated static func == (lhs: LiveShelfOutcome, rhs: LiveShelfOutcome) -> Bool {
			switch (lhs, rhs) {
			case (.pending, .pending):
				return true
			case (.subscribed(let a), .subscribed(let b)):
				return a === b
			case (.needsVerification(let urlA, let feedA), .needsVerification(let urlB, let feedB)):
				return urlA == urlB && feedA === feedB
			case (.pausedForRateLimit(let a), .pausedForRateLimit(let b)):
				return a == b
			case (.requiresSignIn, .requiresSignIn):
				return true
			case (.failed(let a), .failed(let b)):
				return a == b
			default:
				return false
			}
		}
	}

	struct LiveShelfResult: Identifiable {
		let id: String
		let url: URL
		let title: String
		var outcome: LiveShelfOutcome
	}

	static func createLiveShelvesSerially(
		candidates: [LinkTriageParser.LiveShelfCandidate],
		titles: [String: String],
		userEditedTitleIDs: Set<String>? = nil,
		containers: [String: Container],
		icons: [String: CustomIcon?],
		account: Account,
		onProgress: @escaping ([LiveShelfResult]) -> Void
	) async -> [LiveShelfResult] {
		var results = candidates.map {
			LiveShelfResult(
				id: $0.id,
				url: $0.url,
				title: titles[$0.id] ?? $0.suggestedTitle,
				outcome: .pending
			)
		}
		onProgress(results)

		for (index, candidate) in candidates.enumerated() {
			if Task.isCancelled {
				break
			}
			if candidate.requiresAO3SignIn && !AO3SessionStore.isSignedIn {
				results[index].outcome = .requiresSignIn
				onProgress(results)
				continue
			}
			if let resumeDate = AO3RateLimit.activeResumeDate(), resumeDate > Date(), AO3Link.isAO3Host(candidate.url) {
				results[index].outcome = .pausedForRateLimit(resumeDate)
				onProgress(results)
				continue
			}

			let container = containers[candidate.id] ?? account
			let trimmedTitle = titles[candidate.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
			let explicitEditedName: String?
			if let userEditedTitleIDs {
				if userEditedTitleIDs.contains(candidate.id), let trimmedTitle, !trimmedTitle.isEmpty {
					explicitEditedName = trimmedTitle
				} else {
					explicitEditedName = nil
				}
			} else {
				explicitEditedName = (trimmedTitle?.isEmpty == false) ? trimmedTitle : candidate.suggestedTitle
			}

			let activityDetail = explicitEditedName ?? candidate.suggestedTitle
			do {
				let feed: Feed = try await ActivityLog.shared.logActivity(
					owner: .app,
					kind: .addFeed,
					detail: activityDetail
				) {
					try await withCheckedThrowingContinuation { continuation in
						account.createFeed(
							url: candidate.url.absoluteString,
							name: explicitEditedName,
							container: container,
							validateFeed: true
						) { result in
							continuation.resume(with: result)
						}
					}
				}
				if feed.editedName == nil, feed.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
					feed.name = candidate.suggestedTitle
				}
				if let icon = icons[candidate.id].flatMap({ $0 }) {
					feed.customIcon = icon
				}
				ActivityHistoryRecorder.recordImport(
					source: "Smart Add",
					workID: nil,
					bookKey: nil,
					title: feed.nameForDisplay,
					author: nil
				)
				results[index] = LiveShelfResult(id: candidate.id, url: candidate.url, title: feed.nameForDisplay, outcome: .subscribed(feed))
			} catch AccountError.ao3CloudflareChallenge(let challengedURL, let feed) {
				results[index] = LiveShelfResult(
					id: candidate.id,
					url: candidate.url,
					title: feed.nameForDisplay,
					outcome: .needsVerification(challengedURL, feed)
				)
			} catch {
				if let resumeDate = AO3RateLimit.activeResumeDate(), resumeDate > Date() {
					results[index].outcome = .pausedForRateLimit(resumeDate)
				} else {
					ErrorLogNotification.post(sourceName: "Import", sourceID: .importExport, operation: "Subscribing to shelf \(activityDetail)", error: error)
					results[index].outcome = .failed(error.localizedDescription)
				}
			}
			onProgress(results)

			if index + 1 < candidates.count,
			   AO3Link.isAO3Host(candidate.url),
			   AO3RateLimit.activeResumeDate() == nil {
				let delay = 3.5 + Double.random(in: 0.0...0.5)
				try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
			}
		}

		return results
	}
}
