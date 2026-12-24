//
//  SeriesOmnibusExportSheet.swift
//  NetNewsWire-iOS
//

import SwiftUI
import UIKit
import Account
import AO3Kit
import Articles

struct SeriesOmnibusPartRow: Identifiable {
	var id: Int { partIndex }
	let partIndex: Int
	let title: String
	let wordCount: Int
	let isPresent: Bool
	let isRestricted: Bool
	let article: Article?
	var isSelected: Bool
}

@MainActor
final class SeriesOmnibusExportViewModel: ObservableObject {

	let seriesName: String
	let ao3SeriesID: String?
	let preferredFeedID: String
	let account: Account?

	@Published var parts: [SeriesOmnibusPartRow] = []
	@Published private(set) var authorLine = ""
	@Published private(set) var isLoading = false
	@Published private(set) var fetchingPartIndex: Int?
	@Published private(set) var isFetchingAllMissing = false
	@Published private(set) var isExporting = false
	@Published private(set) var exportProgress: Double = 0
	@Published var isRateLimited = false
	@Published var errorMessage: String?
	@Published var exportedURL: URL?

	var isAO3SignedIn: Bool {
		AO3SessionStore.isSignedIn
	}

	var presentParts: [SeriesOmnibusPartRow] {
		parts.filter(\.isPresent)
	}

	var selectedPresentParts: [SeriesOmnibusPartRow] {
		parts.filter { $0.isPresent && $0.isSelected }
	}

	var missingParts: [SeriesOmnibusPartRow] {
		parts.filter { !$0.isPresent }
	}

	var totalSelectedWords: Int {
		selectedPresentParts.reduce(0) { $0 + $1.wordCount }
	}

	init(seriesName: String, ao3SeriesID: String?, preferredFeedID: String, account: Account?) {
		self.seriesName = seriesName
		self.ao3SeriesID = ao3SeriesID
		self.preferredFeedID = preferredFeedID
		self.account = account
	}

	func reload() async {
		isLoading = true
		defer { isLoading = false }

		guard let account else { return }
		let articles: Set<Article>
		if let ao3SeriesID {
			articles = await account.fetchArticlesAsync(ao3SeriesID: ao3SeriesID)
		} else {
			articles = []
		}

		let report = SeriesGapAnalyzer.analyze(seriesName: seriesName, articles: Array(articles))
		authorLine = report.authors.isEmpty ? "Anonymous" : report.authors.joined(separator: ", ")

		let articlesByID = Dictionary(uniqueKeysWithValues: articles.map { ($0.articleID, $0) })
		let previousSelection = Dictionary(uniqueKeysWithValues: parts.map { ($0.partIndex, $0.isSelected) })

		parts = report.items.map { item in
			let matchedArticle = item.articleID.flatMap { articlesByID[$0] }
			let isPresent = item.isPresent && matchedArticle != nil
			let selected = previousSelection[item.partIndex] ?? isPresent
			return SeriesOmnibusPartRow(
				partIndex: item.partIndex,
				title: item.title,
				wordCount: item.wordCount ?? matchedArticle?.wordCount ?? 0,
				isPresent: isPresent,
				isRestricted: matchedArticle?.isRestricted ?? false,
				article: matchedArticle,
				isSelected: isPresent ? selected : false
			)
		}
	}

	func toggleSelection(for partIndex: Int) {
		guard let idx = parts.firstIndex(where: { $0.partIndex == partIndex && $0.isPresent }) else { return }
		parts[idx].isSelected.toggle()
	}

	func fetchMissingParts(targetPartIndex: Int? = nil) async {
		guard let ao3SeriesID, let account else { return }
		isRateLimited = false
		errorMessage = nil
		if let targetPartIndex {
			fetchingPartIndex = targetPartIndex
		} else {
			isFetchingAllMissing = true
		}
		defer {
			fetchingPartIndex = nil
			isFetchingAllMissing = false
		}

		let result = await AO3SeriesNavigator.importSeriesOneTime(
			ao3SeriesID: ao3SeriesID,
			feedID: preferredFeedID,
			account: account
		)
		if let failure = result.failure {
			if case .rateLimited = failure {
				isRateLimited = true
			} else {
				errorMessage = "Could not fetch missing series parts from AO3."
			}
		}
		await reload()
	}

	func exportOmnibus() async {
		let inputs: [SeriesOmnibusEPUBGenerator.PartInput] = selectedPresentParts.compactMap { row in
			guard let article = row.article else { return nil }
			return SeriesOmnibusEPUBGenerator.PartInput(partIndex: row.partIndex, article: article)
		}
		guard !inputs.isEmpty else { return }

		isExporting = true
		exportProgress = 0.05
		errorMessage = nil
		defer { isExporting = false }

		do {
			let url = try await SeriesOmnibusEPUBGenerator.generateOmnibusEPUB(
				seriesName: seriesName,
				parts: inputs,
				account: account
			) { progress in
				Task { @MainActor [weak self] in
					self?.exportProgress = progress
				}
			}
			exportedURL = url
		} catch {
			errorMessage = error.localizedDescription
		}
	}
}

struct SeriesOmnibusExportSheet: View {

	@Environment(\.dismiss) private var dismiss
	@StateObject private var viewModel: SeriesOmnibusExportViewModel

	init(seriesName: String, ao3SeriesID: String?, preferredFeedID: String, account: Account?) {
		_viewModel = StateObject(wrappedValue: SeriesOmnibusExportViewModel(
			seriesName: seriesName,
			ao3SeriesID: ao3SeriesID,
			preferredFeedID: preferredFeedID,
			account: account
		))
	}

	var body: some View {
		NavigationStack {
			List {
				Section {
					VStack(alignment: .leading, spacing: 3) {
						Text(viewModel.seriesName)
							.font(.headline)
						Text("\(viewModel.authorLine) · \(viewModel.presentParts.count)/\(viewModel.parts.count) in library · \(viewModel.totalSelectedWords.formatted())w")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					.padding(.vertical, 2)
				}
				.surfacePaletteRowBackground()

				if viewModel.isRateLimited {
					Section {
						HStack {
							Text("AO3 Rate Limit (429)")
								.font(.subheadline.weight(.semibold))
							Spacer()
							Button("Retry") {
								Task { await viewModel.fetchMissingParts() }
							}
							.buttonStyle(.bordered)
						}
					}
					.surfacePaletteRowBackground()
				}

				if let errorMessage = viewModel.errorMessage {
					Section {
						Text(errorMessage)
							.font(.footnote)
							.foregroundStyle(.red)
					}
					.surfacePaletteRowBackground()
				}

				if !viewModel.isAO3SignedIn && viewModel.missingParts.contains(where: \.isRestricted) {
					Section {
						Text("Sign in to AO3 to fetch locked parts.")
							.font(.footnote)
							.foregroundStyle(.red)
					}
					.surfacePaletteRowBackground()
				}

				Section("Parts (\(viewModel.selectedPresentParts.count) Selected)") {
					if viewModel.isLoading && viewModel.parts.isEmpty {
						HStack {
							Spacer()
							ProgressView()
							Spacer()
						}
					} else {
						ForEach(viewModel.parts) { part in
							let locked = !part.isPresent && part.isRestricted && !viewModel.isAO3SignedIn
							let isFetching = viewModel.fetchingPartIndex == part.partIndex || viewModel.isFetchingAllMissing
							HStack(spacing: 10) {
								if part.isPresent {
									Button {
										viewModel.toggleSelection(for: part.partIndex)
									} label: {
										Image(systemName: part.isSelected ? "checkmark.circle.fill" : "circle")
											.foregroundStyle(part.isSelected ? Color.accentColor : .secondary)
											.font(.title3)
									}
									.buttonStyle(.plain)
								} else {
									Text("--")
										.font(.caption.weight(.semibold))
										.foregroundStyle(.secondary)
										.frame(width: 24)
								}

								VStack(alignment: .leading, spacing: 2) {
									Text("Part \(part.partIndex): \(part.title)")
										.font(.subheadline)
									Text(part.isPresent ? "\(part.wordCount.formatted())w" : (part.isRestricted ? "Not in library (Locked)" : "Not in library"))
										.font(.caption)
										.foregroundStyle(.secondary)
								}

								Spacer()

								if !part.isPresent {
									Button(isFetching ? "Fetching..." : "Fetch") {
										Task { await viewModel.fetchMissingParts(targetPartIndex: part.partIndex) }
									}
									.font(.footnote.weight(.semibold))
									.buttonStyle(.borderedProminent)
									.controlSize(.small)
									.disabled(locked || isFetching || viewModel.ao3SeriesID == nil)
								}
							}
							.opacity(part.isPresent && !part.isSelected ? 0.55 : 1.0)
						}

						if viewModel.missingParts.count >= 2 {
							Button {
								Task { await viewModel.fetchMissingParts() }
							} label: {
								HStack {
									Spacer()
									Text(viewModel.isFetchingAllMissing ? "Fetching Missing Parts..." : "Fetch All Missing (\(viewModel.missingParts.count))")
									Spacer()
								}
							}
							.disabled(viewModel.isFetchingAllMissing || viewModel.fetchingPartIndex != nil || viewModel.ao3SeriesID == nil)
						}
					}
				}
				.surfacePaletteRowBackground()

				if viewModel.isExporting {
					Section {
						VStack(alignment: .leading, spacing: 6) {
							HStack {
								Text("Packaging EPUB...")
									.font(.footnote)
								Spacer()
								Text("\(Int(viewModel.exportProgress * 100))%")
									.font(.footnote)
									.foregroundStyle(.secondary)
							}
							ProgressView(value: viewModel.exportProgress)
						}
					}
					.surfacePaletteRowBackground()
				}
			}
			.surfacePaletteListBackground()
			.navigationTitle("Export Omnibus")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Export") {
						Task { await viewModel.exportOmnibus() }
					}
					.disabled(viewModel.selectedPresentParts.isEmpty || viewModel.isExporting)
				}
			}
			.sheet(item: Binding(
				get: { viewModel.exportedURL.map { OmnibusExportShareItem(url: $0) } },
				set: { if $0 == nil { viewModel.exportedURL = nil } }
			)) { item in
				OmnibusShareSheet(url: item.url)
			}
			.task {
				await viewModel.reload()
			}
		}
	}
}

private struct OmnibusExportShareItem: Identifiable {
	let id = UUID()
	let url: URL
}

private struct OmnibusShareSheet: UIViewControllerRepresentable {
	let url: URL

	func makeUIViewController(context: Context) -> UIActivityViewController {
		UIActivityViewController(activityItems: [url], applicationActivities: nil)
	}

	func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
