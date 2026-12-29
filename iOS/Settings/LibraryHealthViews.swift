//
//  LibraryHealthViews.swift
//  NetNewsWire-iOS
//

import SwiftUI
import Account
import AO3Kit
import Articles
import RSWeb

enum StaleWIPAgeFilter: String, CaseIterable, Identifiable, Sendable {
	case all
	case over6m
	case over1y
	case over2y

	var id: String { rawValue }

	var title: String {
		switch self {
		case .all: return "All"
		case .over6m: return "> 6m"
		case .over1y: return "> 1y"
		case .over2y: return "> 2y"
		}
	}

	var minimumDays: Int {
		switch self {
		case .all: return 0
		case .over6m: return 180
		case .over1y: return 365
		case .over2y: return 730
		}
	}
}

enum StaleWIPDateBasis: String, CaseIterable, Identifiable, Sendable {
	case ao3Updated
	case dateAdded

	var id: String { rawValue }

	var title: String {
		switch self {
		case .ao3Updated: return "AO3 Updated"
		case .dateAdded: return "Date Added"
		}
	}
}

struct StaleWIPItem: Identifiable {
	let id: String
	let bookKey: String
	let article: Article
	let title: String
	let author: String
	let chapterLabel: String
	let updatedDays: Int
	let addedDays: Int
}

@MainActor
final class StaleWIPsViewModel: ObservableObject {

	@Published private(set) var allItems: [StaleWIPItem] = []
	@Published var ageFilter: StaleWIPAgeFilter = .over1y
	@Published var dateBasis: StaleWIPDateBasis = .ao3Updated
	@Published var selectedIDs = Set<String>()
	@Published var dismissedBookKeys: Set<String>
	@Published private(set) var isLoading = false
	@Published private(set) var isChecking = false
	@Published var statusMessage: String?
	@Published var isRateLimited = false

	private let articlesProvider: @MainActor () async -> [Article]
	private let checkWork: @MainActor (Article) -> AO3UpdateCheckStart
	private let saveDismissed: @MainActor (Set<String>) -> Void

	init(
		dismissedBookKeys: Set<String> = AppDefaults.shared.dismissedStaleWIPBookKeys,
		articlesProvider: @escaping @MainActor () async -> [Article] = { await StaleWIPsViewModel.fetchAllAccountArticles() },
		checkWork: @escaping @MainActor (Article) -> AO3UpdateCheckStart = { AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: $0) },
		saveDismissed: @escaping @MainActor (Set<String>) -> Void = { AppDefaults.shared.dismissedStaleWIPBookKeys = $0 }
	) {
		self.dismissedBookKeys = dismissedBookKeys
		self.articlesProvider = articlesProvider
		self.checkWork = checkWork
		self.saveDismissed = saveDismissed
	}

	var filteredItems: [StaleWIPItem] {
		let minDays = ageFilter.minimumDays
		return allItems.filter { item in
			guard !dismissedBookKeys.contains(item.bookKey) else { return false }
			let ageDays = dateBasis == .ao3Updated ? item.updatedDays : item.addedDays
			return ageDays >= minDays
		}
	}

	var selectedVisibleItems: [StaleWIPItem] {
		filteredItems.filter { selectedIDs.contains($0.id) }
	}

	func reload(now: Date = Date()) async {
		isLoading = true
		defer { isLoading = false }

		let articles = await articlesProvider()
		var seenKeys = Set<String>()
		var built: [StaleWIPItem] = []

		for article in articles {
			guard article.isComplete == false else { continue }
			let key = article.bookKey.isEmpty ? article.articleID : article.bookKey
			guard seenKeys.insert(key).inserted else { continue }

			let updatedDate = article.dateModified ?? article.datePublished ?? article.status.dateArrived
			let addedDate = article.status.dateArrived
			let updatedDays = max(0, Int(now.timeIntervalSince(updatedDate) / 86400))
			let addedDays = max(0, Int(now.timeIntervalSince(addedDate) / 86400))

			let chapterCurrent = article.chapterCurrent.map(String.init) ?? "?"
			let chapterTotal = article.chapterTotal.map(String.init) ?? "?"
			let author = article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "Anonymous"

			built.append(StaleWIPItem(
				id: article.articleID,
				bookKey: key,
				article: article,
				title: article.title ?? "Untitled Work",
				author: author.isEmpty ? "Anonymous" : author,
				chapterLabel: "\(chapterCurrent)/\(chapterTotal)",
				updatedDays: updatedDays,
				addedDays: addedDays
			))
		}

		allItems = built.sorted { lhs, rhs in
			lhs.updatedDays > rhs.updatedDays
		}
	}

	func toggleSelection(for item: StaleWIPItem) {
		if selectedIDs.contains(item.id) {
			selectedIDs.remove(item.id)
		} else {
			selectedIDs.insert(item.id)
		}
	}

	func dismiss(_ item: StaleWIPItem) {
		dismissedBookKeys.insert(item.bookKey)
		selectedIDs.remove(item.id)
		saveDismissed(dismissedBookKeys)
	}

	func checkSelectedWorks() async {
		let targets = selectedVisibleItems
		guard !targets.isEmpty else { return }
		isChecking = true
		isRateLimited = false
		defer { isChecking = false }

		var started = 0
		checkLoop: for item in targets {
			let result = checkWork(item.article)
			switch result {
			case .started:
				started += 1
			case .throttled:
				isRateLimited = true
				break checkLoop
			default:
				break
			}
		}
		if started > 0 {
			statusMessage = "Checking \(started) WIP(s) for updates on AO3."
		} else if !isRateLimited {
			statusMessage = NSLocalizedString("No selected WIPs were eligible to check right now.", comment: "Stale WIPs none started")
		}
	}

	@MainActor
	static func fetchAllAccountArticles() async -> [Article] {
		var combined: [Article] = []
		var seen = Set<String>()
		for account in AccountManager.shared.activeAccounts {
			let unread = await account.fetchArticlesAsync(.unread())
			let read = await account.fetchArticlesAsync(.read())
			for article in unread.union(read) {
				if seen.insert(article.articleID).inserted {
					combined.append(article)
				}
			}
		}
		return combined
	}
}

struct StaleWIPsView: View {

	var onOpenArticle: ((Article) -> Void)?
	@StateObject private var viewModel = StaleWIPsViewModel()

	var body: some View {
		List {
			if viewModel.isRateLimited {
				Section {
					HStack {
						Text("AO3 Rate Limit (429)")
							.font(.subheadline.weight(.semibold))
						Spacer()
						Button("Retry") {
							Task { await viewModel.checkSelectedWorks() }
						}
						.buttonStyle(.bordered)
					}
				}
				.surfacePaletteRowBackground()
			}

			if let status = viewModel.statusMessage {
				Section {
					Text(status)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				.surfacePaletteRowBackground()
			}

			Section {
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 8) {
						ForEach(StaleWIPAgeFilter.allCases) { filter in
							Button {
								viewModel.ageFilter = filter
							} label: {
								Text(filter.title)
									.font(.footnote.weight(.semibold))
									.padding(.horizontal, 12)
									.padding(.vertical, 6)
									.background(
										Capsule().fill(viewModel.ageFilter == filter ? Color.accentColor : Color.secondary.opacity(0.15))
									)
									.foregroundStyle(viewModel.ageFilter == filter ? Color.white : Color.primary)
							}
							.buttonStyle(.plain)
						}
					}
					.padding(.vertical, 2)
				}

				Picker("Date Basis", selection: $viewModel.dateBasis) {
					ForEach(StaleWIPDateBasis.allCases) { basis in
						Text(basis.title).tag(basis)
					}
				}
				.pickerStyle(.segmented)
			}
			.surfacePaletteRowBackground()

			Section("WIPs (\(viewModel.filteredItems.count))") {
				if viewModel.isLoading && viewModel.filteredItems.isEmpty {
					HStack {
						Spacer()
						ProgressView()
						Spacer()
					}
				} else if viewModel.filteredItems.isEmpty {
					Text("No stale WIPs match this filter.")
						.foregroundStyle(.secondary)
				} else {
					ForEach(viewModel.filteredItems) { item in
						let isSelected = viewModel.selectedIDs.contains(item.id)
						let ageDays = viewModel.dateBasis == .ao3Updated ? item.updatedDays : item.addedDays
						let ageYears = String(format: "%.1fy", Double(ageDays) / 365.0)
						HStack(spacing: 10) {
							Button {
								viewModel.toggleSelection(for: item)
							} label: {
								Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
									.foregroundStyle(isSelected ? Color.accentColor : .secondary)
									.font(.title3)
							}
							.buttonStyle(.plain)

							VStack(alignment: .leading, spacing: 2) {
								Text(item.title)
									.font(.subheadline.weight(.semibold))
									.lineLimit(2)
								Text("\(item.author) · Ch \(item.chapterLabel) · \(ageYears)")
									.font(.caption)
									.foregroundStyle(.secondary)
							}
							.contentShape(Rectangle())
							.onTapGesture {
								if let onOpenArticle {
									onOpenArticle(item.article)
								} else {
									viewModel.toggleSelection(for: item)
								}
							}

							Spacer()

							Button("Dismiss") {
								viewModel.dismiss(item)
							}
							.font(.footnote)
							.foregroundStyle(.secondary)
							.buttonStyle(.borderless)
						}
						.opacity(isSelected ? 1.0 : 0.65)
					}
				}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.navigationTitle("Stale WIPs")
		.navigationBarTitleDisplayMode(.inline)
		.safeAreaInset(edge: .bottom) {
			VStack(spacing: 0) {
				Divider()
				Button {
					Task { await viewModel.checkSelectedWorks() }
				} label: {
					Text(viewModel.isChecking ? "Checking..." : "Check Selected (\(viewModel.selectedVisibleItems.count))")
						.font(.headline)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 10)
				}
				.buttonStyle(.borderedProminent)
				.disabled(viewModel.selectedVisibleItems.isEmpty || viewModel.isChecking)
				.padding(.horizontal, 16)
				.padding(.vertical, 10)
			}
			.background(.bar)
		}
		.task {
			await viewModel.reload()
		}
	}
}

struct SeriesGapEntry: Identifiable, Sendable {
	var id: String { report.seriesKey }
	let report: SeriesGapReport
	let preferredFeedID: String
	let isRestricted: Bool
}

@MainActor
final class SeriesGapsViewModel: ObservableObject {

	@Published private(set) var entries: [SeriesGapEntry] = []
	@Published private(set) var isLoading = false
	@Published private(set) var fetchingSeriesKey: String?
	@Published private(set) var isFetchingAll = false
	@Published var isRateLimited = false
	@Published var isOffline = false
	@Published var statusMessage: String?

	var isAO3SignedIn: Bool {
		AO3SessionStore.isSignedIn
	}

	var fetchableEntries: [SeriesGapEntry] {
		entries.filter { entry in
			entry.report.ao3SeriesID != nil && (!entry.isRestricted || isAO3SignedIn)
		}
	}

	func reload() async {
		isLoading = true
		defer { isLoading = false }

		let articles = await StaleWIPsViewModel.fetchAllAccountArticles()
		var articlesBySeriesName: [String: [Article]] = [:]
		var canonicalNameByKey: [String: String] = [:]

		for article in articles {
			guard let seriesEntries = article.series, !seriesEntries.isEmpty else { continue }
			for entry in seriesEntries {
				let key = entry.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
				guard !key.isEmpty else { continue }
				if canonicalNameByKey[key] == nil {
					canonicalNameByKey[key] = entry.name
				}
				articlesBySeriesName[key, default: []].append(article)
			}
		}

		var built: [SeriesGapEntry] = []
		for (key, groupArticles) in articlesBySeriesName {
			guard let seriesName = canonicalNameByKey[key] else { continue }
			let report = SeriesGapAnalyzer.analyze(seriesName: seriesName, articles: groupArticles)
			guard !report.missingIndices.isEmpty else { continue }
			let preferredFeedID = groupArticles.first?.feedID ?? ""
			let hasRestricted = groupArticles.contains { $0.isRestricted == true }
			built.append(SeriesGapEntry(report: report, preferredFeedID: preferredFeedID, isRestricted: hasRestricted))
		}

		entries = built.sorted { lhs, rhs in
			lhs.report.seriesName.localizedCaseInsensitiveCompare(rhs.report.seriesName) == .orderedAscending
		}
	}

	func fetchMissing(for entry: SeriesGapEntry) async {
		guard fetchingSeriesKey == nil else { return }
		guard NetworkMonitor.shared.isConnected else {
			isOffline = true
			statusMessage = NSLocalizedString("You're offline. Connect to the internet to fetch missing series works.", comment: "Series gaps offline message")
			return
		}
		guard let seriesID = entry.report.ao3SeriesID,
			  let account = AccountManager.shared.activeAccounts.first else {
			return
		}
		fetchingSeriesKey = entry.id
		isRateLimited = false
		isOffline = false
		defer { fetchingSeriesKey = nil }

		let result = await AO3SeriesNavigator.importSeriesOneTime(
			ao3SeriesID: seriesID,
			feedID: entry.preferredFeedID,
			account: account
		)
		if let failure = result.failure {
			switch failure {
			case .rateLimited:
				isRateLimited = true
				statusMessage = "Could not finish fetching \(entry.report.seriesName)."
			case .network(let message):
				if !NetworkMonitor.shared.isConnected {
					isOffline = true
					statusMessage = NSLocalizedString("You're offline. Connect to the internet to fetch missing series works.", comment: "Series gaps offline message")
					return
				}
				statusMessage = message
			default:
				statusMessage = "Could not finish fetching \(entry.report.seriesName)."
			}
		} else {
			statusMessage = "Synced \(entry.report.seriesName): \(result.newWorkCount) new work(s) added."
		}
		await reload()
	}

	func fetchAllMissing() async {
		let targets = fetchableEntries
		guard !targets.isEmpty else { return }
		guard NetworkMonitor.shared.isConnected else {
			isOffline = true
			statusMessage = NSLocalizedString("You're offline. Connect to the internet to fetch missing series works.", comment: "Series gaps offline message")
			return
		}
		isFetchingAll = true
		isRateLimited = false
		isOffline = false
		defer { isFetchingAll = false }

		for entry in targets {
			if Task.isCancelled { break }
			await fetchMissing(for: entry)
			if Task.isCancelled || isRateLimited || isOffline || !NetworkMonitor.shared.isConnected { break }
		}
	}
}

struct SeriesGapsView: View {

	@StateObject private var viewModel = SeriesGapsViewModel()

	var body: some View {
		List {
			if viewModel.isRateLimited {
				Section {
					HStack {
						Text("AO3 Rate Limit (429)")
							.font(.subheadline.weight(.semibold))
						Spacer()
						Button("Retry") {
							Task { await viewModel.fetchAllMissing() }
						}
						.buttonStyle(.bordered)
					}
				}
				.surfacePaletteRowBackground()
			}

			if !viewModel.isAO3SignedIn && viewModel.entries.contains(where: \.isRestricted) {
				Section {
					Text("Sign in to AO3 to fetch locked series parts.")
						.font(.footnote)
						.foregroundStyle(.red)
				}
				.surfacePaletteRowBackground()
			}

			if let status = viewModel.statusMessage {
				Section {
					Text(status)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				.surfacePaletteRowBackground()
			}

			Section("Series (\(viewModel.entries.count))") {
				if viewModel.isLoading && viewModel.entries.isEmpty {
					HStack {
						Spacer()
						ProgressView()
						Spacer()
					}
				} else if viewModel.entries.isEmpty {
					Text("No missing series parts detected.")
						.foregroundStyle(.secondary)
				} else {
					ForEach(viewModel.entries) { entry in
						let report = entry.report
						let locked = entry.isRestricted && !viewModel.isAO3SignedIn
						let isFetching = viewModel.fetchingSeriesKey == entry.id || viewModel.isFetchingAll
						let missingText = report.missingIndices.map(String.init).joined(separator: ", ")

						VStack(alignment: .leading, spacing: 8) {
							VStack(alignment: .leading, spacing: 2) {
								Text(report.seriesName)
									.font(.subheadline.weight(.semibold))
								Text("\(report.authors.joined(separator: ", ")) · \(report.presentIndices.count)/\(report.totalKnownParts)")
									.font(.caption)
									.foregroundStyle(.secondary)
							}

							ProgressView(value: report.coverageFraction)

							HStack {
								Text("Missing: Pt \(missingText)\(entry.isRestricted ? " (Locked)" : "")")
									.font(.caption)
									.foregroundStyle(.secondary)
								Spacer()
								Button(isFetching ? "Fetching..." : "Fetch") {
									Task { await viewModel.fetchMissing(for: entry) }
								}
								.font(.footnote.weight(.semibold))
								.buttonStyle(.borderedProminent)
								.controlSize(.small)
								.disabled(locked || isFetching || viewModel.fetchingSeriesKey != nil || report.ao3SeriesID == nil)
							}
						}
						.padding(.vertical, 4)
					}
				}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.navigationTitle("Series Gaps")
		.navigationBarTitleDisplayMode(.inline)
		.safeAreaInset(edge: .bottom) {
			VStack(spacing: 0) {
				Divider()
				Button {
					Task { await viewModel.fetchAllMissing() }
				} label: {
					Text(
						viewModel.isFetchingAll
							? "Fetching All..."
							: (viewModel.fetchableEntries.isEmpty ? "All Caught Up" : "Fetch All Missing (\(viewModel.fetchableEntries.count))")
					)
					.font(.headline)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 10)
				}
				.buttonStyle(.borderedProminent)
				.disabled(viewModel.fetchableEntries.isEmpty || viewModel.isFetchingAll || viewModel.fetchingSeriesKey != nil)
				.padding(.horizontal, 16)
				.padding(.vertical, 10)
			}
			.background(.bar)
		}
		.task {
			await viewModel.reload()
		}
	}
}
