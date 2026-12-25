//
//  DinosaursView.swift
//  NetNewsWire-iOS
//
//  Created by Stuart Breckenridge on 09/06/2026.
//  Copyright © 2026 Ranchero Software. All rights reserved.
//

import SwiftUI
import RSCore

struct DinosaursView: View {

	// MARK: State
	@StateObject private var model = DinosaursViewModel()
	@State private var dinosaurPendingDeletion: DinosaurRow?
	@State private var showDeleteConfirmation = false
	@State private var homePageURL: HomePageURL?

	// MARK: Constants
	let dismissAndPresent: (_ dinosaur: DinosaurRow) -> Void
	let openWork: (_ articleID: String, _ accountID: String) -> Void

	init(
		dismissAndPresent: @escaping (_ dinosaur: DinosaurRow) -> Void,
		openWork: @escaping (_ articleID: String, _ accountID: String) -> Void = { _, _ in }
	) {
		self.dismissAndPresent = dismissAndPresent
		self.openWork = openWork
	}

	var body: some View {
		List {
			Section {
				Picker("Mode", selection: $model.mode) {
					Text("Shelves").tag(DinosaursViewModel.Mode.shelves)
					Text("Stalled Works").tag(DinosaursViewModel.Mode.works)
				}
				.pickerStyle(.segmented)
				.onChange(of: model.mode) { _ in
					Task { @MainActor in
						await model.refresh()
					}
				}
			}
			.surfacePaletteRowBackground()

			if model.mode == .shelves {
				shelvesSection
			} else {
				stalledWorksSection
			}

			Section {
			} footer: {
				helpFooter
			}
		}
		.surfacePaletteListBackground()
		.navigationTitle("🦖 Dinosaurs")
		.navigationBarTitleDisplayMode(.inline)
		.task {
			model.sortBy(.lastArticleDate, ascending: true)
			await model.refresh()
		}
		.sheet(item: $homePageURL) { homePageURL in
			InAppBrowserSheetView(url: homePageURL.url)
		}
		.alert("Delete Shelf", isPresented: $showDeleteConfirmation, actions: {
			Button(role: .destructive) {
				if let dinosaur = dinosaurPendingDeletion {
					let deletion = DinosaurDeletion(feed: dinosaur.feed,
													account: dinosaur.account,
													containers: dinosaur.account.existingContainers(withFeed: dinosaur.feed))
					model.performDeletions([deletion])
					Task { @MainActor in
						await model.refresh()
					}
					dinosaurPendingDeletion = nil
				}

			} label: {
				Text("Delete", comment: "Delete button")
			}
		}, message: {
			Text("Are you sure you want to delete the shelf “\(dinosaurPendingDeletion?.feedName ?? "")”?", comment: "Delete shelf confirmation text.")
		})

	}
}

// MARK: - Private

private extension DinosaursView {

	var shelvesSection: some View {
		Section {
			ForEach(model.rows) { dinosaur in
				DinosaurRowView(dinosaur: dinosaur)
					.swipeActions(edge: .trailing, allowsFullSwipe: false) {
						Button {
							dinosaurPendingDeletion = dinosaur
							showDeleteConfirmation = true
						} label: {
							Image(systemName: "trash")
						}
						.tint(.red)
						.help("Delete Shelf")

						Menu {
							Button {
								dismissAndPresent(dinosaur)
							} label: {
								Text("Go to Shelf", comment: "Go to Shelf")
								Image(systemName: "arrow.up.right")
							}
							Button {
								guard let homePage = dinosaur.feed.homePageURL,
									  let url = URL(string: homePage) else {
									return
								}
								if AppDefaults.shared.useSystemBrowser {
									UIApplication.shared.open(url, options: [:])
								} else {
									homePageURL = HomePageURL(url: url)
								}
							} label: {
								Text("Open Home Page", comment: "Command")
								Image(systemName: "safari")
							}

							Button {
								UIPasteboard.general.string = dinosaur.feedURL
								Haptics.notification(.success)
							} label: {
								Text("Copy Shelf URL", comment: "Command")
								Image(systemName: "doc.on.doc")
							}
						} label: {
							Label("More", systemImage: "ellipsis")
						}
						.labelStyle(.iconOnly)
						.help("Menu: Go to Shelf, Open Home Page, Copy Shelf URL")
					}
			}
		} header: {
			VStack(alignment: .leading) {
				Text("Show shelves that haven’t updated in…", comment: "Show stale shelves text")
					.font(.subheadline)
					.foregroundStyle(Color.primary)
				Picker("", selection: $model.monthThreshold) {
					ForEach(DinosaursViewModel.shelfThresholdOptions, id: \.self) { month in
						Text("\(month) months", comment: "Dinosaur staleness threshold in months").tag(month)
					}
				}
				.pickerStyle(.segmented)
				.padding(.bottom, 12)
				.onChange(of: model.monthThreshold) { _ in
					Task { @MainActor in
						await model.refresh()
					}
				}
			}
		} footer: {
			if model.rows.isEmpty {
				Text("No dinosaurs", comment: "No dinosaurs footer text.")
			} else {
				Text("Swipe a shelf to show the action menu and delete button.", comment: "Dinosaurs swipe hint.")
					.padding(.top, 8)
			}
		}
		.surfacePaletteRowBackground()
	}

	var stalledWorksSection: some View {
		Section {
			ForEach(model.stalledWorkRows) { work in
				VStack(alignment: .leading, spacing: 4) {
					HStack {
						Text(verbatim: work.title)
							.font(.headline)
							.lineLimit(2)
						Spacer()
						if model.checkingWorkIDs.contains(work.articleID) {
							ProgressView()
						}
					}
					HStack(spacing: 8) {
						Text(verbatim: work.shelfName)
						if let chapters = work.chapterProgressText {
							Text("•")
							Text("Ch. \(chapters)")
						}
						Text("•")
						Text(verbatim: work.lastUpdatedAt.formatted(date: .abbreviated, time: .omitted))
					}
					.font(.caption)
					.foregroundStyle(.secondary)

					if let status = model.workStatusMessages[work.articleID], !status.isEmpty {
						Text(status)
							.font(.caption2)
							.foregroundStyle(.secondary)
					}
				}
				.padding(.vertical, 2)
				.contentShape(Rectangle())
				.onTapGesture {
					openWork(work.articleID, work.accountID)
				}
				.swipeActions(edge: .trailing, allowsFullSwipe: false) {
					Button {
						Task { await model.checkForUpdates(work: work) }
					} label: {
						Label("Check for Updates", systemImage: "arrow.clockwise")
					}
					.tint(.blue)
					.disabled(model.checkingWorkIDs.contains(work.articleID))

					if let ao3Link = work.ao3Link {
						Button {
							UIPasteboard.general.string = ao3Link
							Haptics.notification(.success)
						} label: {
							Label("Copy AO3 Link", systemImage: "doc.on.doc")
						}
						.tint(.gray)
					}
				}
				.contextMenu {
					Button {
						openWork(work.articleID, work.accountID)
					} label: {
						Label("Open Work", systemImage: "book")
					}
					Button {
						Task { await model.checkForUpdates(work: work) }
					} label: {
						Label("Check for Updates", systemImage: "arrow.clockwise")
					}
					if let ao3Link = work.ao3Link {
						Button {
							UIPasteboard.general.string = ao3Link
							Haptics.notification(.success)
						} label: {
							Label("Copy AO3 Link", systemImage: "doc.on.doc")
						}
					}
				}
			}
		} header: {
			VStack(alignment: .leading) {
				Text("Show incomplete works not updated in…")
					.font(.subheadline)
					.foregroundStyle(Color.primary)
				Picker("", selection: $model.workMonthThreshold) {
					ForEach(DinosaursViewModel.workThresholdOptions, id: \.self) { month in
						Text("\(month) months").tag(month)
					}
				}
				.pickerStyle(.segmented)
				.padding(.bottom, 12)
				.onChange(of: model.workMonthThreshold) { _ in
					Task { @MainActor in
						await model.refresh()
					}
				}
			}
		} footer: {
			if model.stalledWorkRows.isEmpty {
				Text("No stalled works found for this threshold.")
			} else {
				Text("Tap a work to open it, or swipe to check AO3 for updates or copy its link. No network requests are made until you check.")
					.padding(.top, 8)
			}
		}
		.surfacePaletteRowBackground()
	}

	var helpFooter: some View {
		Text(model.mode == .shelves
			? "Lists feeds with no recent article, based on the response code and date the app last saw for each. Ambrosia feeds are ordered by AO3 publish date, so a stale-looking feed usually just means no new or updated work has posted — not that anything is broken."
			: "Lists incomplete works in your local library whose last AO3 update date is older than the selected threshold. Reading this list is 100% local and never hits AO3 automatically.")
			.font(.footnote)
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.top, 8)
	}
}

private struct HomePageURL: Identifiable {

	let url: URL

	var id: String { url.absoluteString }
}
