//
//  AO3SeriesPreviewSheet.swift
//  Nectar
//
//  Read-only ephemeral preview sheet for an AO3 series tapped inside the reader.
//

import SwiftUI
import Account
import AO3Kit
import Articles

@MainActor
final class AO3SeriesPreviewViewModel: ObservableObject {

	enum LoadState: Equatable {
		case idle
		case loading
		case loaded
		case failed(String)
	}

	let seriesID: String
	private let account: Account?
	private var loadGeneration: UInt64 = 0

	@Published private(set) var seriesTitle: String?
	@Published private(set) var entries: [AO3SeriesListingExtractor.WorkListingEntry] = []
	@Published private(set) var localArticleIDsByWorkID: [String: String] = [:]
	@Published private(set) var hasNextPage = false
	@Published private(set) var totalPages: Int?
	@Published private(set) var currentPage = 0
	@Published private(set) var isLoadingMore = false
	@Published private(set) var paginationErrorMessage: String?
	@Published private(set) var loadState: LoadState = .idle

	init(seriesID: String, account: Account?) {
		self.seriesID = seriesID
		self.account = account
	}

	var navigationTitle: String {
		if let seriesTitle, !seriesTitle.isEmpty {
			return seriesTitle
		}
		return String(format: NSLocalizedString("Series %@", comment: "Fallback title for AO3 series preview"), seriesID)
	}

	var localAccount: Account? {
		account
	}

	func loadInitialIfNeeded() async {
		guard case .idle = loadState else { return }
		await reload()
	}

	func reload() async {
		loadGeneration &+= 1
		let generation = loadGeneration
		loadState = .loading
		paginationErrorMessage = nil
		currentPage = 0
		entries = []
		localArticleIDsByWorkID = [:]
		hasNextPage = false
		totalPages = nil
		await fetchPage(1, isInitial: true, generation: generation)
	}

	func loadNextPage() async {
		guard hasNextPage, !isLoadingMore else { return }
		let generation = loadGeneration
		paginationErrorMessage = nil
		isLoadingMore = true
		defer { isLoadingMore = false }
		await fetchPage(currentPage + 1, isInitial: false, generation: generation)
	}

	private func fetchPage(_ page: Int, isInitial: Bool, generation: UInt64) async {
		let result = await AO3SeriesListingFetcher.fetchListingPage(ao3SeriesID: seriesID, page: page)
		guard generation == loadGeneration, !Task.isCancelled else { return }
		switch result {
		case .html(let html):
			let parsedTitle = AO3SeriesListingExtractor.extractSeriesTitle(fromSeriesListingHTML: html)
			let (works, nextPage, pages) = AO3SeriesListingExtractor.workPermalinks(fromSeriesListingHTML: html)
			if isInitial, let parsedTitle, !parsedTitle.isEmpty {
				seriesTitle = parsedTitle
			}
			let existingWorkIDs = Set(entries.map(\.workID))
			let newWorks = works.filter { !existingWorkIDs.contains($0.workID) }
			entries.append(contentsOf: newWorks)
			currentPage = page
			hasNextPage = nextPage
			totalPages = pages
			paginationErrorMessage = nil
			loadState = .loaded
			await resolveLocalMatches(for: newWorks, generation: generation)

		case .failure(let failure):
			if isInitial {
				loadState = .failed(Self.message(for: failure))
			} else {
				paginationErrorMessage = Self.message(for: failure)
			}
		}
	}

	private func resolveLocalMatches(for works: [AO3SeriesListingExtractor.WorkListingEntry], generation: UInt64) async {
		guard let account, !works.isEmpty else { return }
		let bookKeys = Set(works.compactMap { AO3Link.workBookKey(forWorkID: $0.workID) })
		guard !bookKeys.isEmpty else { return }
		let matches = await account.fetchArticlesAsync(bookKeys: bookKeys)
		guard generation == loadGeneration, !Task.isCancelled else { return }
		for article in matches {
			if let workID = AO3Link.workID(fromBookKey: article.bookKey), localArticleIDsByWorkID[workID] == nil {
				localArticleIDsByWorkID[workID] = article.articleID
			}
		}
	}

	private static func message(for failure: AO3FetchFailure) -> String {
		switch failure {
		case .rateLimited:
			return NSLocalizedString("AO3 is rate limiting requests right now. Try again in a moment.", comment: "AO3 series preview rate limited")
		case .challenge:
			return NSLocalizedString("AO3 requested verification before showing this series.", comment: "AO3 series preview Cloudflare challenge")
		case .listingRestricted, .signInRequired, .sessionEnded:
			return NSLocalizedString("Sign in to your AO3 account to view this series.", comment: "AO3 series preview restricted")
		case .network(let message):
			return message
		default:
			return NSLocalizedString("Couldn't load this series right now.", comment: "AO3 series preview generic failure")
		}
	}
}

struct AO3SeriesPreviewSheet: View {
	@ObservedObject var viewModel: AO3SeriesPreviewViewModel
	let seriesURL: URL
	let onOpenLocalWork: (String, Account?) -> Void
	let onOpenExternalURL: (URL) -> Void
	let onImportSeries: () -> Void
	let onDismiss: () -> Void

	var body: some View {
		NavigationStack {
			content
				.navigationTitle(viewModel.navigationTitle)
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .cancellationAction) {
						Button(NSLocalizedString("Done", comment: "Done")) {
							onDismiss()
						}
					}
					ToolbarItem(placement: .primaryAction) {
						Button(NSLocalizedString("Import", comment: "Import series")) {
							onImportSeries()
						}
					}
				}
		}
		.task {
			await viewModel.loadInitialIfNeeded()
		}
	}

	@ViewBuilder
	private var content: some View {
		switch viewModel.loadState {
		case .idle, .loading:
			ProgressView()
				.frame(maxWidth: .infinity, maxHeight: .infinity)

		case .failed(let message):
			if #available(iOS 17, *) {
				ContentUnavailableView {
					Label(NSLocalizedString("Series Unavailable", comment: "AO3 series preview error title"), systemImage: "books.vertical")
				} description: {
					Text(message)
				} actions: {
					Button(NSLocalizedString("Retry", comment: "Retry loading AO3 series")) {
						Task { await viewModel.reload() }
					}
					Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
						onOpenExternalURL(seriesURL)
					}
				}
			} else {
				VStack(spacing: 12) {
					EmptyStateFallbackView(
						title: Text(NSLocalizedString("Series Unavailable", comment: "AO3 series preview error title")),
						systemImage: "books.vertical",
						message: Text(message)
					)
					HStack(spacing: 12) {
						Button(NSLocalizedString("Retry", comment: "Retry loading AO3 series")) {
							Task { await viewModel.reload() }
						}
						.buttonStyle(.borderedProminent)
						Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
							onOpenExternalURL(seriesURL)
						}
						.buttonStyle(.bordered)
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			}

		case .loaded:
			if viewModel.entries.isEmpty {
				if #available(iOS 17, *) {
					ContentUnavailableView {
						Label(NSLocalizedString("No Works Found", comment: "Empty AO3 series preview"), systemImage: "books.vertical")
					} actions: {
						Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
							onOpenExternalURL(seriesURL)
						}
					}
				} else {
					VStack(spacing: 12) {
						EmptyStateFallbackView(
							title: Text(NSLocalizedString("No Works Found", comment: "Empty AO3 series preview")),
							systemImage: "books.vertical",
							message: nil
						)
						Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
							onOpenExternalURL(seriesURL)
						}
						.buttonStyle(.bordered)
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
				}
			} else {
				List {
					Section {
						ForEach(Array(viewModel.entries.enumerated()), id: \.element.workID) { index, entry in
							let localArticleID = viewModel.localArticleIDsByWorkID[entry.workID]
							Button {
								if let localArticleID {
									onOpenLocalWork(localArticleID, viewModel.localAccount)
								} else if let url = URL(string: entry.permalink) {
									onOpenExternalURL(url)
								}
							} label: {
								AO3SeriesPreviewRow(
									partNumber: entry.partIndex ?? (index + 1),
									entry: entry,
									isInLibrary: localArticleID != nil
								)
							}
							.buttonStyle(.plain)
						}

						if viewModel.hasNextPage {
							if let paginationError = viewModel.paginationErrorMessage {
								VStack(spacing: 8) {
									Text(paginationError)
										.font(.footnote)
										.foregroundStyle(.secondary)
										.multilineTextAlignment(.center)
									Button(NSLocalizedString("Retry", comment: "Retry loading next page of AO3 series")) {
										Task { await viewModel.loadNextPage() }
									}
									.disabled(viewModel.isLoadingMore)
								}
								.frame(maxWidth: .infinity)
								.padding(.vertical, 4)
							} else {
								Button {
									Task { await viewModel.loadNextPage() }
								} label: {
									HStack {
										Spacer()
										if viewModel.isLoadingMore {
											ProgressView()
										} else {
											Text(NSLocalizedString("Load More", comment: "Load next page of AO3 series"))
												.foregroundStyle(Color.accentColor)
										}
										Spacer()
									}
								}
								.disabled(viewModel.isLoadingMore)
							}
						}
					} header: {
						if let totalPages = viewModel.totalPages, totalPages > 1 {
							Text(String(format: NSLocalizedString("%d works (Page %d of %d)", comment: "AO3 series preview header with pages"), viewModel.entries.count, viewModel.currentPage, totalPages))
						} else {
							Text(String(format: NSLocalizedString("%d works", comment: "AO3 series preview work count"), viewModel.entries.count))
						}
					}
				}
				.listStyle(.insetGrouped)
			}
		}
	}
}

private struct AO3SeriesPreviewRow: View {
	let partNumber: Int
	let entry: AO3SeriesListingExtractor.WorkListingEntry
	let isInLibrary: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(alignment: .firstTextBaseline, spacing: 6) {
				Text(String(format: NSLocalizedString("Part %d", comment: "AO3 series part number"), partNumber))
					.font(.caption.weight(.semibold))
					.foregroundStyle(.secondary)
				if entry.isRestricted == true {
					Image(systemName: "lock.fill")
						.font(.caption2)
						.foregroundStyle(.secondary)
				}
				Spacer()
				if isInLibrary {
					Text(NSLocalizedString("In Library", comment: "Badge indicating series work is already imported"))
						.font(.caption2.weight(.medium))
						.foregroundStyle(Color.accentColor)
				}
			}

			Text(entry.title)
				.font(.headline)
				.foregroundStyle(.primary)

			if !entry.authors.isEmpty {
				Text(entry.authors.joined(separator: ", "))
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}

			if let summary = entry.summary, !summary.isEmpty {
				Text(summary)
					.font(.footnote)
					.foregroundStyle(.secondary)
					.lineLimit(3)
			}

			if !metadataLine.isEmpty {
				Text(metadataLine)
					.font(.caption)
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.vertical, 2)
		.contentShape(Rectangle())
	}

	private var metadataLine: String {
		var parts: [String] = []
		if let wordCount = entry.wordCount {
			parts.append("\(wordCount.formatted()) words")
		}
		if let current = entry.chapterCurrent {
			if let total = entry.chapterTotal {
				parts.append("\(current)/\(total) ch")
			} else {
				parts.append("\(current)/? ch")
			}
		}
		if entry.isComplete == true {
			parts.append("Complete")
		}
		return parts.joined(separator: " · ")
	}
}
