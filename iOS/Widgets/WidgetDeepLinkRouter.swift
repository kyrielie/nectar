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

	static func parse(_ url: URL) -> Route? {
		guard url.scheme?.lowercased() == "nectar" else { return nil }
		let host = url.host?.lowercased() ?? ""
		let pathParts = url.pathComponents.filter { $0 != "/" }
		let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

		switch host {
		case "article":
			guard let articleID = pathParts.first, !articleID.isEmpty else { return nil }
			let annotationID = queryItems.first(where: { $0.name == "annotation" })?.value
			return .article(articleID: articleID, annotationID: annotationID)
		case "stats":
			return .stats
		case "search":
			let tag = queryItems.first(where: { $0.name == "tag" })?.value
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

		switch route {
		case .stats:
			coordinator.showReadingStats()

		case .search:
			coordinator.showSearch()

		case .article(let articleID, _):
			Task { @MainActor in
				await openArticle(articleID: articleID, coordinator: coordinator)
			}

		case .randomTBR:
			Task { @MainActor in
				await openRandomTBR(coordinator: coordinator)
			}
		}

		return true
	}

	private static func openArticle(articleID: String, coordinator: SceneCoordinator) async {
		if articleID.hasPrefix("sample-") {
			await WidgetSnapshotWriter.shared.flushNow(force: true)
			return
		}
		for account in AccountManager.shared.activeAccounts {
			if await coordinator.selectArticleDirectly(articleID, account: account) {
				return
			}
		}
	}

	private static func openRandomTBR(coordinator: SceneCoordinator) async {
		let ceiling = WidgetRatingCeilingPreference.current()
		var candidates: [(Account, Article)] = []

		for account in AccountManager.shared.activeAccounts {
			let starred = await account.fetchArticlesAsync(.starred(100))
			for article in starred where WidgetSnapshotWriter.allows(article: article, ceiling: ceiling) {
				candidates.append((account, article))
			}
		}

		guard let pick = candidates.randomElement() else {
			if WidgetSnapshotWriter.shared.lastWrittenSnapshot == nil && WidgetSnapshotStore.load() == nil {
				await WidgetSnapshotWriter.shared.flushNow(force: true)
			}
			return
		}
		_ = await coordinator.selectArticleDirectly(pick.1.articleID, account: pick.0)
	}
}
