//
//  AO3WorkInfoSheet.swift
//  Nectar
//
//  Quick modal sheet presenting full AO3 metadata, stats, reading progress,
//  annotation count, series memberships, and quick actions from the reader.
//

import SwiftUI
import UIKit
import Articles
import ArticlesDatabase
import Account
import AO3Kit
import AppChrome
import HexColor
import ErrorLog
import RSParser

@MainActor
final class AO3WorkInfoViewModel: ObservableObject {

	@Published private(set) var article: Article
	@Published private(set) var annotationCount: Int?
	@Published private(set) var historySummary = WorkHistorySummary()
	@Published private(set) var blocklistedKeys = Set<String>()
	@Published private(set) var allowlistedKeys = Set<String>()
	@Published var isCheckingUpdates = false
	@Published var isExportingEPUB = false
	@Published var statusMessage: String?

	private let observerBag = ObserverBag()

	init(article: Article) {
		self.article = article
		observeChapterFetches()
	}

	func loadSupplementaryState() async {
		guard let account = article.account else { return }
		async let annotations = account.fetchAnnotations(forBookKey: article.bookKey)
		async let summary = account.fetchWorkHistorySummaryAsync(forArticleID: article.articleID)
		async let ignoreRules = account.fetchTagIgnoreRulesAsync()
		async let allowRules = account.fetchTagAllowlistRulesAsync()
		annotationCount = (await annotations).count
		historySummary = await summary
		blocklistedKeys = Set((await ignoreRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
		allowlistedKeys = Set((await allowRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
	}

	func reloadTagRules() async {
		let account = article.account ?? AccountManager.shared.defaultAccount
		async let ignoreRules = account.fetchTagIgnoreRulesAsync()
		async let allowRules = account.fetchTagAllowlistRulesAsync()
		blocklistedKeys = Set((await ignoreRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
		allowlistedKeys = Set((await allowRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
	}

	static func ruleKey(category: ArticleTagCategory, value: String) -> String {
		"\(category.rawValue)|\(TagNormalizer.normalize(value))"
	}

	static func supportsAllowlist(for category: ArticleTagCategory) -> Bool {
		switch category {
		case .fandom, .relationship, .character, .freeform, .author:
			return true
		default:
			return false
		}
	}

	func isBlocklisted(category: ArticleTagCategory, value: String) -> Bool {
		blocklistedKeys.contains(Self.ruleKey(category: category, value: value))
	}

	func isAllowlisted(category: ArticleTagCategory, value: String) -> Bool {
		allowlistedKeys.contains(Self.ruleKey(category: category, value: value))
	}

	func toggleBlocklist(category: ArticleTagCategory, value: String) async {
		let account = article.account ?? AccountManager.shared.defaultAccount
		let key = Self.ruleKey(category: category, value: value)
		if blocklistedKeys.contains(key) {
			await account.removeTagIgnoreRuleAsync(kind: category, value: value)
			blocklistedKeys.remove(key)
			Haptics.impact(.light)
			statusMessage = "Removed \"\(value)\" from blacklist."
		} else {
			if allowlistedKeys.contains(key) {
				await account.removeTagAllowlistRuleAsync(kind: category, value: value)
				allowlistedKeys.remove(key)
			}
			_ = await account.addTagIgnoreRuleAsync(kind: category, value: value, label: value)
			blocklistedKeys.insert(key)
			Haptics.notification(.success)
			statusMessage = "Blacklisted \"\(value)\"."
		}
	}

	func toggleAllowlist(category: ArticleTagCategory, value: String) async {
		guard Self.supportsAllowlist(for: category) else { return }
		let account = article.account ?? AccountManager.shared.defaultAccount
		let key = Self.ruleKey(category: category, value: value)
		if allowlistedKeys.contains(key) {
			await account.removeTagAllowlistRuleAsync(kind: category, value: value)
			allowlistedKeys.remove(key)
			Haptics.impact(.light)
			statusMessage = "Removed \"\(value)\" from allowlist."
		} else {
			if blocklistedKeys.contains(key) {
				await account.removeTagIgnoreRuleAsync(kind: category, value: value)
				blocklistedKeys.remove(key)
			}
			_ = await account.addTagAllowlistRuleAsync(kind: category, value: value, label: value)
			allowlistedKeys.insert(key)
			Haptics.notification(.success)
			statusMessage = "Allowlisted \"\(value)\" for crossovers."
		}
	}

	func ignoreThisWork() async {
		guard let workID = AO3FetchPolicy.workID(fromBookKey: article.bookKey) else { return }
		let account = article.account ?? AccountManager.shared.defaultAccount
		_ = await account.addTagIgnoreRuleAsync(kind: .work, value: workID, label: article.title)
		Haptics.notification(.success)
		statusMessage = "This work is now hidden in your library."
	}

	var canCheckForUpdates: Bool {
		AO3FetchPolicy.canCheckForUpdates(for: article)
			&& AO3FetchPolicy.isNetworkRequestAllowed(for: article)
	}

	func checkForUpdates() {
		guard canCheckForUpdates, !isCheckingUpdates else { return }
		isCheckingUpdates = true
		statusMessage = nil
		let startResult = AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
		if startResult != .started {
			isCheckingUpdates = false
			statusMessage = AO3UpdateCheckMessaging.message(for: startResult)
		}
	}

	func exportEPUB() async -> URL? {
		guard !isExportingEPUB else { return nil }
		isExportingEPUB = true
		statusMessage = nil
		defer { isExportingEPUB = false }

		do {
			return try await EPUB3Generator.generateEPUB(for: article, account: article.account)
		} catch {
			ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting EPUB", error: error)
			statusMessage = error.localizedDescription
			return nil
		}
	}

	private func observeChapterFetches() {
		let updateCheckToken = NotificationCenter.default.addObserver(
			forName: .ao3UpdateCheckDidFinish,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
			      let outcome = note.userInfo?[AO3ChapterFetchUserInfoKey.outcome] as? AO3UpdateCheckOutcome else { return }
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID else { return }
				self.isCheckingUpdates = false
				if let account = self.article.account,
				   let refreshed = await account.fetchArticlesAsync(articleIDs: [articleID], includeContent: false).first {
					self.article = refreshed
					self.historySummary = await account.fetchWorkHistorySummaryAsync(forArticleID: articleID)
				}
				self.statusMessage = AO3UpdateCheckMessaging.message(for: outcome)
			}
		}

		let completeToken = NotificationCenter.default.addObserver(
			forName: .ao3ChapterFetchDidComplete,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String else { return }
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID else { return }
				if let account = self.article.account,
				   let refreshed = await account.fetchArticlesAsync(articleIDs: [articleID], includeContent: false).first {
					self.article = refreshed
				}
			}
		}

		let failToken = NotificationCenter.default.addObserver(
			forName: .ao3ChapterFetchDidFail,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String else { return }
			let message = note.userInfo?[AO3ChapterFetchUserInfoKey.message] as? String
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID, self.isCheckingUpdates else { return }
				self.isCheckingUpdates = false
				self.statusMessage = message ?? NSLocalizedString("Update check failed.", comment: "Work info update failed")
			}
		}

		let ignoreRulesToken = NotificationCenter.default.addObserver(
			forName: .TagIgnoreRulesDidChange,
			object: nil,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				await self?.reloadTagRules()
			}
		}

		observerBag.add(updateCheckToken)
		observerBag.add(completeToken)
		observerBag.add(failToken)
		observerBag.add(ignoreRulesToken)
	}
}

private struct ExportedEPUBItem: Identifiable {
	let id = UUID()
	let url: URL
}

private enum ManualShelfSheetMode: Identifiable {
	case copy
	case move(from: Feed)

	var id: String {
		switch self {
		case .copy: return "copy"
		case .move(let feed): return "move-\(feed.feedID)"
		}
	}

	var sheetMode: ManualShelfPickerSheet.Mode {
		switch self {
		case .copy: return .copy
		case .move(let feed): return .move(from: feed)
		}
	}
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
	let activityItems: [Any]
	var onComplete: (() -> Void)?

	func makeUIViewController(context: Context) -> UIActivityViewController {
		let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
		controller.completionWithItemsHandler = { _, _, _, _ in
			onComplete?()
		}
		return controller
	}

	func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct AO3WorkInfoSheet: View {
	@Environment(\.colorScheme) private var colorScheme

	@StateObject private var model: AO3WorkInfoViewModel
	@State private var exportedEPUB: ExportedEPUBItem?
	@State private var omnibusSeriesItem: OmnibusSheetSeriesItem?
	@State private var manualShelfMode: ManualShelfSheetMode?
	private weak var coordinator: SceneCoordinator?
	private let onOpenURL: (URL) -> Void
	private let onOpenSeries: ((ArticleSeriesEntry) -> Void)?
	private let onSearchTag: ((ArticleTagCategory, String) -> Void)?
	private let openHistoryOnAppear: Bool
	@State private var showHistory = false
	@State private var showIgnoreWorkConfirmation = false
	@Environment(\.dismiss) private var dismiss

	init(article: Article, coordinator: SceneCoordinator?, openHistoryOnAppear: Bool = false, onOpenURL: @escaping (URL) -> Void, onOpenSeries: ((ArticleSeriesEntry) -> Void)? = nil, onSearchTag: ((ArticleTagCategory, String) -> Void)? = nil) {
		_model = StateObject(wrappedValue: AO3WorkInfoViewModel(article: article))
		self.coordinator = coordinator
		self.openHistoryOnAppear = openHistoryOnAppear
		self.onOpenURL = onOpenURL
		self.onOpenSeries = onOpenSeries
		self.onSearchTag = onSearchTag
	}

	private var article: Article { model.article }

	private var isAO3Work: Bool {
		AO3Link.workID(fromBookKey: article.bookKey) != nil
			|| article.fandoms?.isEmpty == false
			|| article.ratings?.isEmpty == false
			|| article.wordCount != nil
	}

	var body: some View {
		NavigationStack {
			List {
				Group {
					headerSection
					if let statusMessage = model.statusMessage {
						Section {
							Text(statusMessage)
								.font(.footnote)
								.foregroundStyle(.secondary)
						}
					}
					if isAO3Work {
						if let series = article.series, !series.isEmpty {
							seriesSection(series)
						}
						if let summaryText = cleanedSummary(article.summary), !summaryText.isEmpty {
							Section("Summary") {
								Text(summaryText)
									.font(.subheadline)
									.textSelection(.enabled)
							}
						}
						actionsSection
						if hasAnyTagsOrMetadata {
							tagsSection
						}
						if !ao3StatsItems.isEmpty {
							compactGridSection(title: "AO3 Stats", items: ao3StatsItems)
						}
						if !nectarInfoItems.isEmpty {
							compactGridSection(title: "Nectar Info", items: nectarInfoItems)
						}
					} else {
						nonAO3FallbackSection
						actionsSection
					}
				}
				.surfacePaletteRowBackground()
			}
			.listStyle(.insetGrouped)
			.surfacePaletteListBackground()
			.surfacePaletteNavigationBar()
			.navigationTitle("Work Info")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") { dismiss() }
				}
			}
			.navigationDestination(isPresented: $showHistory) {
				WorkHistoryView(article: model.article)
			}
			.task {
				await model.loadSupplementaryState()
				if openHistoryOnAppear {
					showHistory = true
				}
			}
			.sheet(item: $omnibusSeriesItem) { item in
				SeriesOmnibusExportSheet(
					seriesName: item.entry.name,
					ao3SeriesID: item.entry.ao3ID,
					preferredFeedID: article.feedID,
					account: article.account
				)
			}
			.sheet(item: $exportedEPUB) { item in
				ActivityShareSheet(activityItems: [item.url]) {
					try? FileManager.default.removeItem(at: item.url)
				}
			}
			.sheet(item: $manualShelfMode) { mode in
				if let account = article.account {
					ManualShelfPickerSheet(article: article, account: account, mode: mode.sheetMode)
				}
			}
			.confirmationDialog(
				"Ignore This Work?",
				isPresented: $showIgnoreWorkConfirmation,
				titleVisibility: .visible
			) {
				Button("Ignore Work", role: .destructive) {
					Task {
						await model.ignoreThisWork()
					}
				}
				Button("Cancel", role: .cancel) {}
			} message: {
				Text("This work will be hidden in your library. You can undo this in Settings under Tag & Metadata Blacklist.")
			}
		}
	}

	private var headerSection: some View {
		Section {
			VStack(alignment: .leading, spacing: 8) {
				Text(article.title?.isEmpty == false ? article.title! : "Untitled Work")
					.font(.title3.weight(.semibold))
					.textSelection(.enabled)

				authorLinksView

				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 6) {
						if let isComplete = article.isComplete {
							badge(isComplete ? "Complete" : "In Progress", color: isComplete ? .green : .orange)
						}
						if let current = article.chapterCurrent {
							let total = article.chapterTotal.map(String.init) ?? "?"
							badge("Ch. \(current)/\(total)", color: .secondary)
						}
						if let words = article.wordCount {
							badge("\(words.formatted()) words", color: .secondary)
						}
						if let progress = article.status.readingProgress {
							badge("\(Int((progress * 100).rounded()))% read", color: .accentColor)
						}
						if article.isRestricted == true {
							Label("Restricted", systemImage: "lock.fill")
								.font(.caption.weight(.medium))
								.foregroundStyle(.secondary)
						}
					}
				}
				.padding(.top, 2)

				if article.hasPendingUpdate {
					Label("Pending content update awaiting review", systemImage: "exclamationmark.triangle.fill")
						.font(.caption)
						.foregroundStyle(.orange)
				} else if article.ao3ConfirmedMissingAt != nil {
					Label("Marked missing on AO3", systemImage: "exclamationmark.circle.fill")
						.font(.caption)
						.foregroundStyle(.red)
				}
			}
			.padding(.vertical, 4)
		}
	}

	@ViewBuilder
	private var authorLinksView: some View {
		let authors = Array(article.authors ?? []).sorted { ($0.name ?? "") < ($1.name ?? "") }
		if authors.isEmpty {
			Text("Unknown Author")
				.font(.subheadline)
				.foregroundStyle(.secondary)
		} else {
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 6) {
					Text("By")
						.font(.subheadline)
						.foregroundStyle(.secondary)
					ForEach(authors, id: \.authorID) { author in
						let name = author.name ?? "Unknown"
						let isBlocked = model.isBlocklisted(category: .author, value: name)
						let isAllowed = model.isAllowlisted(category: .author, value: name)
						Menu {
							Button {
								triggerTagSearch(category: .author, value: name)
							} label: {
								Label("Search Library", systemImage: "magnifyingglass")
							}
							Button(role: isBlocked ? nil : .destructive) {
								Task {
									await model.toggleBlocklist(category: .author, value: name)
								}
							} label: {
								Label(isBlocked ? "Remove from Blacklist" : "Ignore Author", systemImage: "eye.slash")
							}
							Button {
								Task {
									await model.toggleAllowlist(category: .author, value: name)
								}
							} label: {
								Label(isAllowed ? "Remove from Allowlist" : "Allowlist Author", systemImage: "checkmark.shield")
							}
							if let urlString = author.url, let url = URL(string: urlString) {
								Button {
									onOpenURL(url)
								} label: {
									Label("Open on AO3", systemImage: "safari")
								}
							}
						} label: {
							Text(name)
								.font(.subheadline.weight(.medium))
								.strikethrough(isBlocked)
								.foregroundStyle(isBlocked ? Color.red : (isAllowed ? Color.green : Color.accentColor))
						}
					}
				}
			}
		}
	}

	private var hasAnyTagsOrMetadata: Bool {
		article.ratings?.isEmpty == false
			|| article.warnings?.isEmpty == false
			|| article.categories?.isEmpty == false
			|| article.fandoms?.isEmpty == false
			|| article.relationships?.isEmpty == false
			|| article.characters?.isEmpty == false
			|| article.additionalTags?.isEmpty == false
			|| (article.language?.isEmpty == false)
			|| article.collections?.isEmpty == false
	}

	private var tagsSection: some View {
		Section("Tags & Metadata") {
			if let ratings = article.ratings, !ratings.isEmpty {
				tagRow(label: "Rating", category: .rating, tags: ratings)
			}
			if let warnings = article.warnings, !warnings.isEmpty {
				tagRow(label: "Archive Warnings", category: .warning, tags: warnings)
			}
			if let categories = article.categories, !categories.isEmpty {
				tagRow(label: "Category", category: .category, tags: categories)
			}
			if let fandoms = article.fandoms, !fandoms.isEmpty {
				tagRow(label: "Fandoms", category: .fandom, tags: fandoms)
			}
			if let relationships = article.relationships, !relationships.isEmpty {
				tagRow(label: "Relationships", category: .relationship, tags: relationships)
			}
			if let characters = article.characters, !characters.isEmpty {
				tagRow(label: "Characters", category: .character, tags: characters)
			}
			if let additionalTags = article.additionalTags, !additionalTags.isEmpty {
				tagRow(label: "Additional Tags", category: .freeform, tags: additionalTags)
			}
			if let language = article.language, !language.isEmpty {
				LabeledContent("Language", value: language)
					.font(.subheadline)
			}
			if let collections = article.collections, !collections.isEmpty {
				collectionRow(collections)
			}
		}
	}

	private var ao3StatsItems: [(label: String, value: String)] {
		var items: [(String, String)] = []
		if let published = article.datePublished {
			items.append(("Published", published.formatted(date: .abbreviated, time: .omitted)))
		}
		if let modified = article.dateModified {
			let sameDayAsPublished = article.datePublished.map {
				Calendar.current.isDate(modified, inSameDayAs: $0)
			} ?? false
			if !sameDayAsPublished {
				let label = article.isComplete == true ? "Completed" : "Updated"
				items.append((label, modified.formatted(date: .abbreviated, time: .omitted)))
			}
		}
		if let kudos = article.kudosCount {
			items.append(("Kudos", kudos.formatted()))
		}
		if let comments = article.commentCount {
			items.append(("Comments", comments.formatted()))
		}
		if let bookmarks = article.bookmarkCount {
			items.append(("Bookmarks", bookmarks.formatted()))
		}
		if let hits = article.hitCount {
			items.append(("Hits", hits.formatted()))
		}
		if let bookmarked = article.dateBookmarked {
			items.append(("Bookmarked", bookmarked.formatted(date: .abbreviated, time: .omitted)))
		}
		return items
	}

	private var nectarInfoItems: [(label: String, value: String)] {
		var items: [(String, String)] = []
		if let feedName = article.feed?.nameForDisplay, !feedName.isEmpty {
			items.append(("Source", feedName))
		}
		let dateAdded = article.membershipDateAdded ?? article.status.dateArrived
		items.append(("Added", dateAdded.formatted(date: .abbreviated, time: .omitted)))
		if let lastOpened = article.status.lastOpenedAt {
			items.append(("Opened", lastOpened.formatted(date: .abbreviated, time: .omitted)))
		}
		if let lastFetched = article.lastPrefaceFetchDate {
			items.append(("Fetched", lastFetched.formatted(date: .abbreviated, time: .omitted)))
		}
		if let progress = article.status.readingProgress {
			items.append(("Progress", "\(Int((progress * 100).rounded()))%"))
		}
		if let annotations = model.annotationCount {
			items.append(("Annotations", annotations.formatted()))
		}
		return items
	}

	private func compactGridSection(title: String, items: [(label: String, value: String)]) -> some View {
		Section(title) {
			LazyVGrid(
				columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
				alignment: .leading,
				spacing: 10
			) {
				ForEach(items, id: \.label) { item in
					VStack(alignment: .leading, spacing: 2) {
						Text(item.label)
							.font(.caption)
							.foregroundStyle(.secondary)
						Text(item.value)
							.font(.subheadline.weight(.medium))
					}
				}
			}
			.padding(.vertical, 4)
		}
	}

	private var nonAO3FallbackSection: some View {
		Section("Details") {
			if let feedName = article.feed?.nameForDisplay, !feedName.isEmpty {
				LabeledContent("Source", value: feedName)
			}
			if let published = article.datePublished {
				LabeledContent("Published", value: published.formatted(date: .abbreviated, time: .shortened))
			}
			if let modified = article.dateModified {
				let sameDayAsPublished = article.datePublished.map {
					Calendar.current.isDate(modified, inSameDayAs: $0)
				} ?? false
				if !sameDayAsPublished {
					LabeledContent("Updated", value: modified.formatted(date: .abbreviated, time: .shortened))
				}
			}
			let dateAdded = article.membershipDateAdded ?? article.status.dateArrived
			LabeledContent("Added", value: dateAdded.formatted(date: .abbreviated, time: .omitted))
			if let lastOpened = article.status.lastOpenedAt {
				LabeledContent("Opened", value: lastOpened.formatted(date: .abbreviated, time: .omitted))
			}
			if let progress = article.status.readingProgress {
				LabeledContent("Reading Progress", value: "\(Int((progress * 100).rounded()))%")
			}
			if let annotations = model.annotationCount {
				LabeledContent("Annotations", value: annotations.formatted())
			}
			if let summaryText = cleanedSummary(article.summary), !summaryText.isEmpty {
				Text(summaryText)
					.font(.subheadline)
					.textSelection(.enabled)
			}
		}
	}

	private func seriesSection(_ entries: [ArticleSeriesEntry]) -> some View {
		Section("Series") {
			ForEach(entries, id: \.self) { entry in
				HStack {
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
							.font(.subheadline.weight(.medium))
						Text("Part \(entry.index)")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					Spacer()
					Button("View Series") {
						if let onOpenSeries {
							onOpenSeries(entry)
						} else {
							let currentArticle = article
							let activeCoordinator = coordinator
							dismiss()
							Task { @MainActor in
								await activeCoordinator?.openAO3SeriesTimeline(for: entry, article: currentArticle)
							}
						}
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					Button {
						omnibusSeriesItem = OmnibusSheetSeriesItem(entry: entry)
					} label: {
						Image(systemName: "books.vertical")
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.accessibilityLabel("Export Series Omnibus")
				}
			}
		}
	}

	private var actionsSection: some View {
		Section("Actions") {
			if model.canCheckForUpdates {
				Button {
					model.checkForUpdates()
				} label: {
					HStack {
						Label("Check for Updates", systemImage: "arrow.clockwise")
						Spacer()
						if model.isCheckingUpdates {
							ProgressView()
						}
					}
				}
				.disabled(model.isCheckingUpdates)

			}

			NavigationLink {
				WorkHistoryView(article: model.article)
			} label: {
				HStack {
					Label("Work History", systemImage: "clock.arrow.circlepath")
					Spacer()
					HStack(spacing: 6) {
						if model.historySummary.hasRegressedRevision {
							Circle()
								.fill(Color.orange)
								.frame(width: 8, height: 8)
						}
						if model.historySummary.totalTextVersions > 0 {
							Text("\(model.historySummary.totalTextVersions)")
								.font(.subheadline)
								.foregroundStyle(.secondary)
						}
					}
				}
			}

			Button {
				Task {
					if let url = await model.exportEPUB() {
						exportedEPUB = ExportedEPUBItem(url: url)
					}
				}
			} label: {
				HStack {
					Label("Export as EPUB", systemImage: "book.pages")
					Spacer()
					if model.isExportingEPUB {
						ProgressView()
					}
				}
			}
			.disabled(model.isExportingEPUB)

			if let url = article.preferredURL {
				Button {
					onOpenURL(url)
				} label: {
					Label(AO3Link.isAO3Host(url) ? "Open on AO3" : "Open in Browser", systemImage: "safari")
				}
			}

			if article.account != nil {
				if let sourceFeed = article.feed, sourceFeed.isManualImportShelf {
					Button {
						manualShelfMode = .move(from: sourceFeed)
					} label: {
						Label("Move to Shelf…", systemImage: "folder")
					}
					Button {
						manualShelfMode = .copy
					} label: {
						Label("Add to Shelf…", systemImage: "plus.rectangle.on.folder")
					}
				} else {
					Button {
						manualShelfMode = .copy
					} label: {
						Label("Add to Manual Shelf…", systemImage: "plus.rectangle.on.folder")
					}
				}
			}

			if AO3FetchPolicy.workID(fromBookKey: article.bookKey) != nil {
				Button(role: .destructive) {
					showIgnoreWorkConfirmation = true
				} label: {
					Label("Ignore This Work", systemImage: "eye.slash")
				}
			}
		}
	}

	private func triggerTagSearch(category: ArticleTagCategory, value: String) {
		if let onSearchTag {
			onSearchTag(category, value)
		} else {
			let activeCoordinator = coordinator
			dismiss()
			Task { @MainActor in
				let state = LibrarySearchState(includedTags: [category: [value]])
				activeCoordinator?.openLibrarySearch(with: state)
			}
		}
	}

	private func tagRow(label: String, category: ArticleTagCategory, tags: [String]) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(label)
				.font(.caption2.weight(.semibold))
				.foregroundStyle(.secondary)
			TagChipFlowLayout(spacing: 4, rowSpacing: 4) {
				ForEach(tags, id: \.self) { tag in
					let baseColors = pillColors(for: tag, category: category)
					let isBlocked = model.isBlocklisted(category: category, value: tag)
					let isAllowed = model.isAllowlisted(category: category, value: tag)
					let pillBg: Color = isBlocked ? Color.red.opacity(0.14) : (isAllowed ? Color.green.opacity(0.14) : baseColors.background)
					let pillFg: Color = isBlocked ? Color.red : (isAllowed ? Color.green : baseColors.foreground)
					Menu {
						Button {
							triggerTagSearch(category: category, value: tag)
						} label: {
							Label("Search Library", systemImage: "magnifyingglass")
						}
						Button(role: isBlocked ? nil : .destructive) {
							Task {
								await model.toggleBlocklist(category: category, value: tag)
							}
						} label: {
							Label(isBlocked ? "Remove from Blacklist" : "Blacklist \"\(tag)\"", systemImage: "eye.slash")
						}
						if AO3WorkInfoViewModel.supportsAllowlist(for: category) {
							Button {
								Task {
									await model.toggleAllowlist(category: category, value: tag)
								}
							} label: {
								Label(isAllowed ? "Remove from Allowlist" : "Allowlist for Crossovers", systemImage: "checkmark.shield")
							}
						}
						if let url = AO3Link.tagURL(for: tag) {
							Button {
								onOpenURL(url)
							} label: {
								Label("Open on AO3", systemImage: "safari")
							}
						}
					} label: {
						Text(tag)
							.font(.caption2)
							.strikethrough(isBlocked)
							.lineLimit(1)
							.padding(.horizontal, 6)
							.padding(.vertical, 2)
							.background(pillBg, in: Capsule())
							.foregroundStyle(pillFg)
					}
				}
			}
		}
		.padding(.vertical, 1)
	}

	private func collectionRow(_ entries: [ArticleCollectionEntry]) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text("Collections")
				.font(.caption2.weight(.semibold))
				.foregroundStyle(.secondary)
			TagChipFlowLayout(spacing: 4, rowSpacing: 4) {
				ForEach(entries, id: \.self) { entry in
					if let slug = entry.slug, let url = AO3Link.collectionURL(slug: slug) {
						Button {
							onOpenURL(url)
						} label: {
							Text(entry.name)
								.font(.caption2)
								.lineLimit(1)
								.padding(.horizontal, 6)
								.padding(.vertical, 2)
								.background(Color.orange.opacity(0.14), in: Capsule())
								.foregroundStyle(Color.orange)
						}
						.buttonStyle(.plain)
					} else {
						Text(entry.name)
							.font(.caption2)
							.lineLimit(1)
							.padding(.horizontal, 6)
							.padding(.vertical, 2)
							.background(Color.orange.opacity(0.14), in: Capsule())
							.foregroundStyle(Color.orange)
					}
				}
			}
		}
		.padding(.vertical, 1)
	}

	private func pillColors(for tag: String, category: ArticleTagCategory) -> (background: Color, foreground: Color) {
		let badgeCategory: BadgeCategory? = switch category {
		case .rating: .rating
		case .warning: .warning
		case .category: .category
		default: nil
		}

		if let badgeCategory {
			let defaults = AppDefaults.shared
			let configured = defaults.badgeColorMode
			let effectivePalette: BadgeColorPalette = configured == .monochrome ? .default : configured
			let pillStyle = defaults.badgePillStyle
			if effectivePalette == .harmony || effectivePalette == .editorial || effectivePalette == .accent || pillStyle != .solid {
				let isDark = colorScheme == .dark
				let surface = defaults.resolvedOKLCHSurface(isDark: isDark)
				let role: OKLCHBadgeRole = switch badgeCategory {
				case .rating: .rating
				case .warning: .warning
				case .category: .category
				case .fandom: .fandom
				}
				let resolved = OKLCHBadgeResolver.resolve(
					role: role,
					palette: effectivePalette,
					pillStyle: pillStyle,
					badgeHarmony: defaults.badgeHarmony,
					seedHue: defaults.surfaceSeedHue,
					surface: surface,
					isDark: isDark
				)
				let fg = UIColor(cssHex: resolved.textHex).map(Color.init(uiColor:)) ?? .primary
				if let bgHex = resolved.backgroundHex, let bgUI = UIColor(cssHex: bgHex) {
					return (Color(uiColor: bgUI).opacity(resolved.backgroundAlpha), fg)
				}
				return (fg.opacity(0.14), fg)
			}
			let resolved = BadgeColorTable.colors(for: tag, category: badgeCategory, palette: effectivePalette)
			if effectivePalette == .transparent {
				return (Color(resolved.text).opacity(0.14), Color(resolved.text))
			}
			return (Color(resolved.background), Color(resolved.text))
		}

		switch category {
		case .fandom:
			return (.blue.opacity(0.14), .blue)
		case .relationship:
			return (.pink.opacity(0.14), .pink)
		case .character:
			return (.teal.opacity(0.14), .teal)
		case .freeform:
			return (.purple.opacity(0.12), .purple)
		case .author:
			return (.indigo.opacity(0.14), .indigo)
		case .rating, .warning, .category, .work, .title:
			return (.secondary.opacity(0.14), .primary)
		}
	}

	private func badge(_ text: String, color: Color) -> some View {
		Text(text)
			.font(.caption.weight(.medium))
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(color.opacity(0.15), in: Capsule())
			.foregroundStyle(color)
	}

	private func cleanedSummary(_ html: String?) -> String? {
		WorkInfoSummaryFormatter.format(html)
	}
}

extension ArticleSeriesEntry: @retroactive Identifiable {
	public var id: String { "\(ao3ID ?? name)-\(index)" }
}

private struct OmnibusSheetSeriesItem: Identifiable {
	let id = UUID()
	let entry: ArticleSeriesEntry
}

/// Formats HTML work summaries into clean multi-paragraph plain text while
/// preserving `<p>`, `<br>`, `<div>`, `<blockquote>`, `<li>`, and `<hr>` breaks.
enum WorkInfoSummaryFormatter {
	private static let brRegex = try? NSRegularExpression(pattern: #"<\s*br\s*/?\s*>"#, options: .caseInsensitive)
	private static let hrRegex = try? NSRegularExpression(pattern: #"<\s*hr\s*/?\s*>"#, options: .caseInsensitive)
	private static let blockCloseRegex = try? NSRegularExpression(pattern: #"</\s*(p|div|blockquote|li|h[1-6])\s*>"#, options: .caseInsensitive)
	private static let blockOpenRegex = try? NSRegularExpression(pattern: #"<\s*(p|div|blockquote|li|h[1-6])(\s+[^>]*)?>"#, options: .caseInsensitive)
	private static let tagStripRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#, options: [])

	private static func replace(_ regex: NSRegularExpression?, in text: String, with template: String) -> String {
		guard let regex else { return text }
		let range = NSRange(text.startIndex..., in: text)
		return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
	}

	static func format(_ html: String?) -> String? {
		guard let html, !html.isEmpty else { return nil }
		var text = html
			.replacingOccurrences(of: "\r\n", with: "\n")
			.replacingOccurrences(of: "\r", with: "\n")
		text = replace(brRegex, in: text, with: "\n")
		text = replace(hrRegex, in: text, with: "\n\n")
		text = replace(blockCloseRegex, in: text, with: "\n\n")
		text = replace(blockOpenRegex, in: text, with: "")
		text = replace(tagStripRegex, in: text, with: "")
		text = text.decodingHTMLEntities()

		let lines = text
			.components(separatedBy: "\n")
			.map { $0.trimmingCharacters(in: .whitespaces) }

		var paragraphs: [String] = []
		var emptyRun = 0
		for line in lines {
			if line.isEmpty {
				emptyRun += 1
				if emptyRun == 1, !paragraphs.isEmpty {
					paragraphs.append("")
				}
			} else {
				emptyRun = 0
				paragraphs.append(line)
			}
		}
		while paragraphs.last?.isEmpty == true {
			paragraphs.removeLast()
		}
		let result = paragraphs.joined(separator: "\n")
		return result.isEmpty ? nil : result
	}
}
