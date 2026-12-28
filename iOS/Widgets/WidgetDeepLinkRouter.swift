//
//  WidgetDeepLinkRouter.swift
//  Nectar
//

import Account
import Articles
import Foundation

/// Parses and executes `nectar://` deep links opened from iOS Home Screen and Lock Screen widgets.
@MainActor
enum WidgetDeepLinkRouter {

	enum Route: Equatable {
		case article(articleID: String, annotationID: String?)
		case stats
		case search(tag: String?)
		case randomTBR
	}

	private static var activeRouteTask: Task<Void, Never>?

	static func parse(_ url: URL) -> Route? {
		guard url.scheme?.lowercased() == "nectar" else { return nil }
		let host = url.host?.lowercased() ?? ""
		let pathParts = url.pathComponents.filter { $0 != "/" }
		let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

		switch host {
		case "article":
			let articleID = pathParts.joined(separator: "/")
			guard !articleID.isEmpty else { return nil }
			let rawAnnotation = queryItems.first(where: { $0.name == "annotation" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
			let annotationID = (rawAnnotation?.isEmpty == false) ? rawAnnotation : nil
			return .article(articleID: articleID, annotationID: annotationID)
		case "stats":
			return .stats
		case "search":
			let rawTag = queryItems.first(where: { $0.name == "tag" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
			let tag = (rawTag?.isEmpty == false) ? rawTag : nil
			return .search(tag: tag)
		case "random-tbr":
			return .randomTBR
		default:
			return nil
		}
	}

	@discardableResult
	static func handle(_ url: URL, coordinator: SceneCoordinator) -> Bool {
		guard let route = parse(url) else { return false }
		WidgetSnapshotWriter.shared.startObservingIfNeeded()

		activeRouteTask?.cancel()
		activeRouteTask = Task { @MainActor in
			await coordinator.prepareForExternalRoute()
			guard !Task.isCancelled else { return }

			switch route {
			case .stats:
				coordinator.showReadingStats()

			case .search(let tag):
				if let tag, !tag.isEmpty {
					coordinator.showTagSearch(tag: tag, columnPolicy: .withoutAnimation)
				} else {
					coordinator.showSearch(query: nil, scope: .global, columnPolicy: .withoutAnimation)
				}

			case .article(let articleID, let annotationID):
				await openArticle(articleID: articleID, annotationID: annotationID, coordinator: coordinator)

			case .randomTBR:
				await openRandomTBR(coordinator: coordinator)
			}
		}

		return true
	}

	private static func openArticle(articleID: String, annotationID: String?, coordinator: SceneCoordinator) async {
		if articleID.hasPrefix("sample-") {
			await WidgetSnapshotWriter.shared.flushNow(force: true)
			return
		}
		for account in AccountManager.shared.activeAccounts {
			guard !Task.isCancelled else { return }
			if await coordinator.openArticleAndNavigateToAnnotation(
				articleID: articleID,
				annotationID: annotationID,
				account: account,
				ensureTimeline: true,
				columnPolicy: .withoutAnimation
			) {
				return
			}
		}
		// Stale snapshot entry: refresh widgets so deleted works are cleared.
		await WidgetSnapshotWriter.shared.flushNow(force: true)
	}

	private static func openRandomTBR(coordinator: SceneCoordinator) async {
		let ceiling = WidgetRatingCeilingPreference.current()
		var candidates: [(Account, Article)] = []

		for account in AccountManager.shared.activeAccounts {
			let starred = await account.fetchArticlesAsync(.starred(100))
			let hiddenIDs = await account.tagRules.hiddenArticleIDsAsync(among: Set(starred.map(\.articleID)))
			for article in starred where !hiddenIDs.contains(article.articleID) && WidgetSnapshotWriter.allows(article: article, ceiling: ceiling) {
				candidates.append((account, article))
			}
		}

		guard let pick = candidates.randomElement() else {
			if WidgetSnapshotWriter.shared.lastWrittenSnapshot == nil && WidgetSnapshotStore.load() == nil {
				await WidgetSnapshotWriter.shared.flushNow(force: true)
			}
			coordinator.showReadLaterShelf()
			return
		}
		_ = await coordinator.selectArticleDirectly(pick.1.articleID, account: pick.0, ensureTimeline: true, columnPolicy: .withoutAnimation)
	}
}
