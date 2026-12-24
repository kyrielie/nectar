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
import ErrorLog
import RSParser

@MainActor
final class AO3WorkInfoViewModel: ObservableObject {

	@Published private(set) var article: Article
	@Published private(set) var annotationCount: Int?
	@Published private(set) var historySummary = WorkHistorySummary()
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
		annotationCount = (await annotations).count
		historySummary = await summary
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
				   let refreshed = await account.fetchArticlesAsync(.articleIDs([articleID])).first {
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
				   let refreshed = await account.fetchArticlesAsync(.articleIDs([articleID])).first {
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

		observerBag.add(updateCheckToken)
		observerBag.add(completeToken)
		observerBag.add(failToken)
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

	@StateObject private var model: AO3WorkInfoViewModel
	@State private var exportedEPUB: ExportedEPUBItem?
	@State private var manualShelfMode: ManualShelfSheetMode?
	private weak var coordinator: SceneCoordinator?
	private let onOpenURL: (URL) -> Void
	private let onOpenSeries: ((ArticleSeriesEntry) -> Void)?
	private let openHistoryOnAppear: Bool
	@State private var showHistory = false
	@Environment(\.dismiss) private var dismiss

	init(article: Article, coordinator: SceneCoordinator?, openHistoryOnAppear: Bool = false, onOpenURL: @escaping (URL) -> Void, onOpenSeries: ((ArticleSeriesEntry) -> Void)? = nil) {
		_model = StateObject(wrappedValue: AO3WorkInfoViewModel(article: article))
		self.coordinator = coordinator
		self.openHistoryOnAppear = openHistoryOnAppear
		self.onOpenURL = onOpenURL
		self.onOpenSeries = onOpenSeries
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
						if hasAnyStatsOrReadingState {
							statsAndProgressSection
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
						if let urlString = author.url, let url = URL(string: urlString) {
							Button(name) { onOpenURL(url) }
								.font(.subheadline.weight(.medium))
								.buttonStyle(.borderless)
						} else {
							Text(name)
								.font(.subheadline.weight(.medium))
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

	private var compactStatsItems: [(label: String, value: String)] {
		var items: [(String, String)] = []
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
		if let annotations = model.annotationCount {
			items.append(("Annotations", annotations.formatted()))
		}
		if let lastOpened = article.status.lastOpenedAt {
			items.append(("Opened", lastOpened.formatted(date: .abbreviated, time: .omitted)))
		}
		if let lastFetched = article.lastPrefaceFetchDate {
			items.append(("Fetched", lastFetched.formatted(date: .abbreviated, time: .omitted)))
		} else if let modified = article.dateModified {
			items.append(("Updated", modified.formatted(date: .abbreviated, time: .omitted)))
		}
		return items
	}

	private var hasAnyStatsOrReadingState: Bool {
		!compactStatsItems.isEmpty
	}

	private var statsAndProgressSection: some View {
		Section("Details") {
			LazyVGrid(
				columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
				alignment: .leading,
				spacing: 10
			) {
				ForEach(compactStatsItems, id: \.label) { item in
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
			if let feedName = article.feed?.nameForDisplay {
				LabeledContent("Source", value: feedName)
			}
			if let published = article.datePublished {
				LabeledContent("Published", value: published.formatted(date: .abbreviated, time: .shortened))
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
		}
	}

	private func tagRow(label: String, category: ArticleTagCategory, tags: [String]) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(label)
				.font(.caption2.weight(.semibold))
				.foregroundStyle(.secondary)
			TagChipFlowLayout(spacing: 4, rowSpacing: 4) {
				ForEach(tags, id: \.self) { tag in
					let colors = pillColors(for: tag, category: category)
					Button {
						if let url = AO3Link.tagURL(for: tag) {
							onOpenURL(url)
						}
					} label: {
						Text(tag)
							.font(.caption2)
							.lineLimit(1)
							.padding(.horizontal, 6)
							.padding(.vertical, 2)
							.background(colors.background, in: Capsule())
							.foregroundStyle(colors.foreground)
					}
					.buttonStyle(.plain)
					.contextMenu {
						Button(role: .destructive) {
							Task {
								let account = article.account ?? AccountManager.shared.defaultAccount
								await account.addTagIgnoreRuleAsync(kind: category, value: tag)
							}
						} label: {
							Label("Blacklist \"\(tag)\"", systemImage: "eye.slash")
						}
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
			let configured = AppDefaults.shared.badgeColorMode
			let effectivePalette: BadgeColorPalette = configured == .monochrome ? .default : configured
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
		guard let html, !html.isEmpty else { return nil }
		let cleaned = html.strippingHTML().decodingHTMLEntities().trimmingCharacters(in: .whitespacesAndNewlines)
		return cleaned.isEmpty ? nil : cleaned
	}
}

extension ArticleSeriesEntry: @retroactive Identifiable {
	public var id: String { "\(ao3ID ?? name)-\(index)" }
}
