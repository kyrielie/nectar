//
//  SmartAddSheetView.swift
//  Nectar
//
//  Unified Add Links sheet supporting AO3 works, series, live shelves,
//  RSS/Atom feeds, and opt-in in-triage metadata resolution.
//

import SwiftUI
import UIKit
import Account
import AO3Kit

final class SmartAddHostingController: UIHostingController<AnyView> {}

struct SmartAddSheetView: View {

	static func makeHostingController(
		account: Account,
		initialText: String? = nil,
		onOpenFeed: ((Feed) -> Void)? = nil
	) -> SmartAddHostingController {
		let hostingController = SmartAddHostingController(rootView: AnyView(EmptyView()))
		let observer = SurfacePaletteObserver(traitCollection: hostingController.traitCollection)
		let rootView = SmartAddSheetView(
			account: account,
			initialText: initialText,
			onOpenFeed: onOpenFeed
		)
		.surfacePaletteAware(observer: observer)
		hostingController.rootView = AnyView(rootView)
		hostingController.modalPresentationStyle = .formSheet
		hostingController.observeTraits([.userInterfaceStyle]) { (vc: SmartAddHostingController, previous: UITraitCollection) in
			guard vc.traitCollection.userInterfaceStyle != previous.userInterfaceStyle else { return }
			observer.refresh(for: vc.traitCollection)
		}
		return hostingController
	}

	@StateObject private var model: SmartAddViewModel
	@Environment(\.dismiss) private var dismiss
	@State private var isIgnoredExpanded = false
	@State private var isShowingLogin = false

	let onOpenFeed: ((Feed) -> Void)?

	init(account: Account, initialText: String? = nil, onOpenFeed: ((Feed) -> Void)? = nil) {
		_model = StateObject(wrappedValue: SmartAddViewModel(account: account, initialText: initialText))
		self.onOpenFeed = onOpenFeed
	}

	var body: some View {
		NavigationStack {
			Form {
				if let resumeDate = model.rateLimitResumeDate, resumeDate > Date() {
					Section {
						SmartAddRateLimitBanner(
							message: "AO3 rate limit active until \(resumeDate.formatted(date: .omitted, time: .shortened))."
						)
					}
					.surfacePaletteRowBackground()
				}

				if model.hasSubmitted {
					postImportSection
				} else {
					inputCardSection
					if !model.triageResult.oneTimeItems.isEmpty {
						worksSection
					}
					if !model.triageResult.liveShelves.isEmpty {
						liveShelvesSection
					}
					if !model.triageResult.ignoredLinks.isEmpty {
						ignoredLinksSection
					}
					if model.showLargeBatchNudge {
						Section {
							Text("Large batch selected (~\(model.estimatedBatchSeconds)s paced). AO3 requests are spaced automatically to avoid rate limits.")
								.font(.footnote)
								.foregroundStyle(.secondary)
						}
						.surfacePaletteRowBackground()
					}
				}
			}
			.surfacePaletteListBackground()
			.navigationTitle("Add Links")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(model.hasSubmitted ? "Done" : "Cancel") {
						model.cancelResolution()
						dismiss()
					}
				}
				if !model.hasSubmitted {
					ToolbarItem(placement: .confirmationAction) {
						Button("Add") {
							Task {
								await model.submit()
							}
						}
						.disabled(!model.hasAnySelection || model.isSubmitting)
					}
				}
			}
			.overlay(alignment: .bottom) {
				if let toast = model.toast {
					Text(toast.message)
						.font(.footnote.weight(.medium))
						.foregroundStyle(.white)
						.padding(.horizontal, 14)
						.padding(.vertical, 9)
						.background(Capsule().fill(Color.black.opacity(0.84)))
						.padding(.bottom, 16)
						.transition(.move(edge: .bottom).combined(with: .opacity))
						.accessibilityAddTraits(.isStaticText)
				}
			}
			.animation(.easeInOut(duration: 0.2), value: model.toast)
			.onChange(of: model.toast) { toast in
				if let toast {
					UIAccessibility.post(notification: .announcement, argument: toast.message)
				}
			}
			.onAppear {
				model.checkClipboardOnAppearIfNeeded()
			}
			.sheet(isPresented: $isShowingLogin) {
				AO3LoginRepresentable()
			}
		}
	}

	// MARK: - Input Card

	private var inputCardSection: some View {
		Section {
			VStack(alignment: .leading, spacing: 8) {
				ZStack(alignment: .topLeading) {
					if model.rawText.isEmpty {
						Text("Paste AO3 work links, series, search/tag pages, or RSS/Atom feeds.")
							.font(.subheadline)
							.foregroundStyle(.tertiary)
							.padding(.top, 8)
							.padding(.leading, 4)
							.allowsHitTesting(false)
					}
					TextEditor(text: $model.rawText)
						.font(.subheadline)
						.frame(minHeight: 84, maxHeight: 120)
						.scrollContentBackground(.hidden)
				}

				Divider()

				HStack(spacing: 12) {
					if !model.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						Button("Clear", role: .destructive) {
							model.clearText()
						}
						.font(.footnote.weight(.medium))
						.buttonStyle(.borderless)
					} else {
						Text("Links are sorted automatically below.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}

					Spacer(minLength: 8)

					PasteButton(payloadType: SmartAddPastedPayload.self) { items in
						let joined = items.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
						model.appendPastedText(joined)
					}
					.tint(.accentColor)
					.buttonBorderShape(.capsule)
				}
			}
		}
		.surfacePaletteRowBackground()
	}

	// MARK: - Works Card

	private var worksSection: some View {
		Section {
			if model.resolution != .idle {
				resolutionProgressRow
			}

			ForEach(model.triageResult.oneTimeItems) { item in
				SmartAddOneTimeRow(
					item: item,
					isSelected: model.selectedOneTimeIDs.contains(item.id),
					resolvedState: model.resolvedItems[item.id],
					onToggle: {
						model.toggleOneTime(item.id)
					},
					onRequestSignIn: {
						isShowingLogin = true
					}
				)
			}

			if !model.account.manualImportShelves.isEmpty {
				Picker("Add Works To", selection: $model.useExistingShelf) {
					Text("Existing Shelf").tag(true)
					Text("New Shelf").tag(false)
				}
				.pickerStyle(.segmented)
			}

			if model.useExistingShelf && !model.account.manualImportShelves.isEmpty {
				Picker("Shelf", selection: $model.selectedExistingShelf) {
					ForEach(model.account.manualImportShelves, id: \.feedID) { shelf in
						Text(shelf.nameForDisplay).tag(Optional(shelf))
					}
				}
			} else {
				HStack {
					TextField("Shelf Name", text: $model.newShelfName)
					Button("+ Date") {
						model.appendTodayDateToShelfName()
					}
					.buttonStyle(.bordered)
				}
			}

			if hasSelectedSeries {
				Text("Expands up to 3 pages when added")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		} header: {
			HStack {
				Text("Works")
				Spacer()
				if model.resolution == .idle {
					if model.hasUnresolvedSelectedOneTimeItems {
						Button("Resolve Metadata") {
							model.startResolution()
						}
						.font(.footnote.weight(.medium))
						.textCase(nil)
					} else if !model.selectedOneTimeIDs.isEmpty {
						Label("Resolved", systemImage: "checkmark.circle.fill")
							.font(.caption.weight(.medium))
							.foregroundStyle(.green)
							.textCase(nil)
					}
				}
			}
		}
		.surfacePaletteRowBackground()
	}

	private var hasSelectedSeries: Bool {
		model.triageResult.oneTimeItems.contains { item in
			guard model.selectedOneTimeIDs.contains(item.id) else { return false }
			if case .series = item.kind {
				return true
			}
			return false
		}
	}

	@ViewBuilder
	private var resolutionProgressRow: some View {
		switch model.resolution {
		case .idle:
			EmptyView()
		case .running(let completed, let total):
			VStack(alignment: .leading, spacing: 8) {
				Text("Resolving metadata (\(completed) of \(total))")
					.font(.footnote.weight(.medium))
				ProgressView(value: Double(completed), total: Double(max(total, 1)))
				HStack(spacing: 12) {
					Button("Pause") {
						model.pauseResolution()
					}
					.font(.footnote.weight(.medium))
					.buttonStyle(.bordered)
					Button("Cancel", role: .destructive) {
						model.cancelResolution()
					}
					.font(.footnote.weight(.medium))
					.buttonStyle(.borderless)
				}
			}
			.padding(.vertical, 2)
		case .paused(let completed, let total):
			VStack(alignment: .leading, spacing: 8) {
				Text("Paused, \(completed) of \(total) resolved")
					.font(.footnote.weight(.medium))
				ProgressView(value: Double(completed), total: Double(max(total, 1)))
				HStack(spacing: 12) {
					Button("Resume") {
						model.resumeResolution()
					}
					.font(.footnote.weight(.medium))
					.buttonStyle(.bordered)
					Button("Cancel", role: .destructive) {
						model.cancelResolution()
					}
					.font(.footnote.weight(.medium))
					.buttonStyle(.borderless)
				}
			}
			.padding(.vertical, 2)
		case .rateLimited(let completed, let total, _):
			VStack(alignment: .leading, spacing: 8) {
				Text("Paused, \(completed) of \(total) resolved")
					.font(.footnote.weight(.medium))
				ProgressView(value: Double(completed), total: Double(max(total, 1)))
					.tint(.orange)
				SmartAddRateLimitBanner(
					message: "AO3 rate limit hit.",
					actionTitle: "Retry Remaining",
					onAction: {
						model.retryRemainingResolution()
					}
				)
			}
			.padding(.vertical, 2)
		}
	}

	// MARK: - Live Shelves Card

	private var liveShelvesSection: some View {
		Section {
			ForEach(model.triageResult.liveShelves) { candidate in
				SmartAddLiveShelfRow(
					candidate: candidate,
					isSelected: model.selectedLiveShelfIDs.contains(candidate.id),
					title: Binding(
						get: { model.shelfTitles[candidate.id] ?? candidate.suggestedTitle },
						set: { model.shelfTitles[candidate.id] = $0 }
					),
					isAO3SignedIn: model.isAO3SignedIn,
					onToggle: {
						model.toggleLiveShelf(candidate)
					},
					onRequestSignIn: {
						isShowingLogin = true
					}
				)
			}
		} header: {
			Text("Live Shelves")
		} footer: {
			if model.triageResult.liveShelves.count > 1 {
				Text("Off by default. Selecting a shelf subscribes and fetches page 1 immediately; AO3 listing shelves do not auto-refresh in the background.")
			}
		}
		.surfacePaletteRowBackground()
	}

	// MARK: - Other Links Card

	private var ignoredLinksSection: some View {
		Section {
			DisclosureGroup("Other Links (\(model.triageResult.ignoredLinks.count))", isExpanded: $isIgnoredExpanded) {
				ForEach(model.triageResult.ignoredLinks) { link in
					SmartAddIgnoredLinkRow(
						link: link,
						isSelected: model.selectedIgnoredIDs.contains(link.id),
						onToggle: {
							model.toggleIgnored(link)
						}
					)
				}
			}
		} footer: {
			Text("Unrecognized links are skipped by default. Select any to try subscribing as a feed.")
		}
		.surfacePaletteRowBackground()
	}

	// MARK: - Post-Import

	private var postImportSection: some View {
		Section("Import") {
			if model.worksImportStatus != .none {
				worksImportRow
			}

			if model.truncatedSeriesCount > 0 {
				Text("\(model.truncatedSeriesCount) series truncated at 3 pages to respect AO3 rate limits.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			ForEach(model.liveShelfResults) { result in
				liveShelfResultRow(result)
			}

			if let feed = model.importedFeed {
				Button("Open Shelf") {
					dismiss()
					onOpenFeed?(feed)
				}
			}

			Button("Import More Works") {
				model.resetToEmpty()
			}
			.disabled(model.isImportInFlight)
		}
		.surfacePaletteRowBackground()
	}

	@ViewBuilder
	private var worksImportRow: some View {
		switch model.worksImportStatus {
		case .none:
			EmptyView()
		case .saving:
			HStack(spacing: 10) {
				ProgressView()
				Text("Saving works")
					.font(.subheadline)
			}
		case .expandingSeries(let processed, let total):
			VStack(alignment: .leading, spacing: 6) {
				Text("Expanding series \(processed) of \(total)")
					.font(.subheadline)
				ProgressView(value: Double(processed), total: Double(max(total, 1)))
			}
			.padding(.vertical, 2)
		case .rateLimited(let unprocessedSeries, _):
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 8) {
					Image(systemName: "pause.circle")
						.foregroundStyle(.orange)
					Text("Import paused")
						.font(.subheadline.weight(.medium))
				}
				SmartAddRateLimitBanner(
					message: "AO3 rate limit hit (\(unprocessedSeries) series left)",
					actionTitle: "Retry Remaining",
					onAction: {
						Task {
							await model.retryRemainingImport()
						}
					}
				)
			}
			.padding(.vertical, 2)
		case .done(let newWorks, let existingWorks, let seriesProcessed):
			HStack(alignment: .top, spacing: 10) {
				Image(systemName: "checkmark.circle.fill")
					.foregroundStyle(.green)
				VStack(alignment: .leading, spacing: 2) {
					if newWorks == 0 && existingWorks > 0 {
						let workWord = existingWorks == 1 ? "work" : "works"
						Text("Already in \"\(model.targetShelfDisplayName)\" (\(existingWorks) \(workWord))")
							.font(.subheadline)
					} else if existingWorks > 0 {
						Text("\(newWorks) added to \"\(model.targetShelfDisplayName)\" (\(existingWorks) already in shelf)")
							.font(.subheadline)
					} else {
						Text("\(newWorks) added to \"\(model.targetShelfDisplayName)\"")
							.font(.subheadline)
					}
					if seriesProcessed > 0 {
						Text("\(seriesProcessed) series processed")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}
		}
	}

	@ViewBuilder
	private func liveShelfResultRow(_ result: SmartAddImportCoordinator.LiveShelfResult) -> some View {
		HStack(alignment: .center, spacing: 10) {
			Text(result.title)
				.font(.subheadline)
				.lineLimit(1)
			Spacer(minLength: 8)
			switch result.outcome {
			case .pending:
				ProgressView()
			case .subscribed:
				Label("Subscribed", systemImage: "checkmark.circle.fill")
					.font(.caption.weight(.medium))
					.foregroundStyle(.green)
			case .pausedForRateLimit(let date):
				Text("Paused until \(date.formatted(date: .omitted, time: .shortened))")
					.font(.caption)
					.foregroundStyle(.orange)
			case .requiresSignIn:
				Label(AO3FetchFailure.signInRequired.localizedMessage, systemImage: "xmark.circle")
					.font(.caption)
					.foregroundStyle(.red)
					.multilineTextAlignment(.trailing)
			case .failed(let message):
				Label(message, systemImage: "xmark.circle")
					.font(.caption)
					.foregroundStyle(.red)
					.multilineTextAlignment(.trailing)
			}
		}
	}
}

private struct SmartAddPastedPayload: Transferable {
	let text: String

	static var transferRepresentation: some TransferRepresentation {
		ProxyRepresentation(importing: { (url: URL) in
			SmartAddPastedPayload(text: url.absoluteString)
		})
		ProxyRepresentation(importing: { (string: String) in
			SmartAddPastedPayload(text: string)
		})
	}
}
