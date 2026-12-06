//
//  SmartAddSheetView.swift
//  Nectar
//

import SwiftUI
import Account
import AO3Kit

struct SmartAddSheetView: View {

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
						Label {
							Text("AO3 rate limit active until \(resumeDate.formatted(date: .omitted, time: .shortened)).")
						} icon: {
							Image(systemName: "exclamationmark.triangle.fill")
								.foregroundStyle(.orange)
						}
					}
				}

				if model.hasSubmitted {
					postImportSection
				} else if model.triageResult.isEmpty && !model.isEditingText {
					emptyStateSection
				} else {
					utilityBarSection
					if model.isEditingText {
						Section("Links") {
							TextEditor(text: $model.rawText)
								.frame(minHeight: 120)
						}
					}
					if !model.triageResult.oneTimeItems.isEmpty {
						oneTimeItemsSection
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
					}
				}
			}
			.navigationTitle("Add Links")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(model.hasSubmitted ? "Done" : "Cancel") {
						dismiss()
					}
				}
				if !model.hasSubmitted && !model.triageResult.isEmpty {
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
			.onAppear {
				model.checkClipboardOnAppearIfNeeded()
			}
			.onReceive(NotificationCenter.default.publisher(for: AO3ImportMetadataQueue.progressNotification)) { _ in
				Task {
					await model.refreshQueueState()
				}
			}
			.sheet(isPresented: $isShowingLogin) {
				AO3LoginRepresentable()
			}
		}
	}

	private var emptyStateSection: some View {
		Section {
			VStack(spacing: 12) {
				Text("Paste AO3 work links, series, search/tag pages, or RSS/Atom feeds.")
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
				PasteButton(payloadType: SmartAddPastedPayload.self) { items in
					let joined = items.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
					model.appendPastedText(joined)
				}
				if let pasteFeedback = model.pasteFeedback {
					Text(pasteFeedback)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 8)

			TextEditor(text: $model.rawText)
				.frame(minHeight: 120)
		}
	}

	private var utilityBarSection: some View {
		Section {
			HStack {
				PasteButton(payloadType: SmartAddPastedPayload.self) { items in
					let joined = items.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
					model.appendPastedText(joined)
				}
				Spacer()
				Button(model.isEditingText ? "Done Editing" : "Edit Text") {
					model.isEditingText.toggle()
				}
				Button("Clear", role: .destructive) {
					model.clearText()
				}
			}
			if let pasteFeedback = model.pasteFeedback {
				Text(pasteFeedback)
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
	}

	private var oneTimeItemsSection: some View {
		Section {
			HStack {
				Text("Works & Series (\(model.triageResult.oneTimeItems.count))")
					.font(.headline)
				Spacer()
				Button("All") {
					model.selectedOneTimeIDs = Set(model.triageResult.oneTimeItems.map(\.id))
				}
				.buttonStyle(.borderless)
				Button("None") {
					model.selectedOneTimeIDs.removeAll()
				}
				.buttonStyle(.borderless)
			}

			ForEach(model.triageResult.oneTimeItems) { item in
				Toggle(isOn: Binding(
					get: { model.selectedOneTimeIDs.contains(item.id) },
					set: { isOn in
						if isOn {
							model.selectedOneTimeIDs.insert(item.id)
						} else {
							model.selectedOneTimeIDs.remove(item.id)
						}
					}
				)) {
					VStack(alignment: .leading, spacing: 2) {
						Text(item.url.absoluteString)
							.font(.subheadline)
							.lineLimit(1)
						if case .series = item.kind {
							Text(model.fetchMetadataInBackground ? "Expands up to 3 pages" : "Adds series placeholder")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
					}
				}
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

			Toggle("Fetch titles & tags in background", isOn: $model.fetchMetadataInBackground)
		}
	}

	private var liveShelvesSection: some View {
		Section {
			ForEach(model.triageResult.liveShelves) { candidate in
				liveShelfRow(for: candidate)
			}
		} header: {
			Text("Subscribable Shelves (\(model.triageResult.liveShelves.count))")
		} footer: {
			Text("Off by default. Turning a shelf on subscribes and fetches page 1 immediately; AO3 listing shelves do not auto-refresh in the background.")
		}
	}

	private func liveShelfRow(for candidate: LinkTriageParser.LiveShelfCandidate) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Toggle(isOn: Binding(
				get: { model.selectedLiveShelfIDs.contains(candidate.id) },
				set: { isOn in
					if isOn {
						model.selectedLiveShelfIDs.insert(candidate.id)
					} else {
						model.selectedLiveShelfIDs.remove(candidate.id)
					}
				}
			)) {
				VStack(alignment: .leading, spacing: 2) {
					TextField("Title", text: Binding(
						get: { model.shelfTitles[candidate.id] ?? candidate.suggestedTitle },
						set: { model.shelfTitles[candidate.id] = $0 }
					))
					Text(candidate.url.absoluteString)
						.font(.caption2)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}

			if candidate.wasNormalizedFromBareProfileOrCollection {
				Text("Normalized to \(candidate.url.path)")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			if candidate.exceedsLongURLLimit {
				Toggle("Confirm long URL (> 4096 chars)", isOn: Binding(
					get: { model.longURLConfirmedIDs.contains(candidate.id) },
					set: { isOn in
						if isOn {
							model.longURLConfirmedIDs.insert(candidate.id)
						} else {
							model.longURLConfirmedIDs.remove(candidate.id)
						}
					}
				))
				.font(.caption)
			}

			if candidate.requiresAO3SignIn && !model.isAO3SignedIn {
				Button("Sign In to AO3") {
					isShowingLogin = true
				}
				.font(.caption)
			}
		}
	}

	private var ignoredLinksSection: some View {
		Section {
			DisclosureGroup("Other Links (\(model.triageResult.ignoredLinks.count))", isExpanded: $isIgnoredExpanded) {
				ForEach(model.triageResult.ignoredLinks) { link in
					ignoredLinkRow(for: link)
				}
			}
		}
	}

	private func ignoredLinkRow(for link: LinkTriageParser.IgnoredLink) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Toggle(link.url.absoluteString, isOn: Binding(
				get: { model.selectedIgnoredIDs.contains(link.id) },
				set: { isOn in
					if isOn {
						model.selectedIgnoredIDs.insert(link.id)
					} else {
						model.selectedIgnoredIDs.remove(link.id)
					}
				}
			))
			.font(.caption)

			if model.selectedIgnoredIDs.contains(link.id),
			   link.url.absoluteString.count > LinkTriageParser.longURLCharacterLimit {
				Toggle("Confirm long URL (> 4096 chars)", isOn: Binding(
					get: { model.longURLConfirmedIDs.contains(link.id) },
					set: { isOn in
						if isOn {
							model.longURLConfirmedIDs.insert(link.id)
						} else {
							model.longURLConfirmedIDs.remove(link.id)
						}
					}
				))
				.font(.caption)
			}
		}
	}

	private var postImportSection: some View {
		Section("Import Results") {
			if model.importedWorkCount > 0 {
				Text("Imported \(model.importedWorkCount) work(s).")
			}
			if model.importedSeriesCount > 0 {
				Text("Processed \(model.importedSeriesCount) series.")
			}
			if model.truncatedSeriesCount > 0 {
				Text("\(model.truncatedSeriesCount) series truncated at 3 pages to respect AO3 rate limits.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			ForEach(model.liveShelfResults) { result in
				HStack {
					Text(result.title)
					Spacer()
					switch result.outcome {
					case .pending:
						ProgressView()
					case .subscribed:
						Image(systemName: "checkmark.circle.fill")
							.foregroundStyle(.green)
					case .pausedForRateLimit(let date):
						Text("Paused until \(date.formatted(date: .omitted, time: .shortened))")
							.font(.caption)
							.foregroundStyle(.orange)
					case .failed(let message):
						Text(message)
							.font(.caption)
							.foregroundStyle(.red)
					}
				}
			}
			if model.fetchMetadataInBackground && model.queueTotal > 0 {
				VStack(alignment: .leading, spacing: 8) {
					ProgressView(value: Double(model.queueCompleted), total: Double(max(1, model.queueTotal)))
					Text("Metadata: \(model.queueCompleted) / \(model.queueTotal)")
						.font(.caption)
						.foregroundStyle(.secondary)
					HStack {
						Button(model.queueIsPaused ? "Resume" : "Pause") {
							Task {
								await model.togglePauseMetadataQueue()
							}
						}
						.buttonStyle(.bordered)
						Button("Cancel Remaining", role: .destructive) {
							Task {
								await model.cancelMetadataQueue()
							}
						}
						.buttonStyle(.bordered)
					}
				}
			}
			if let feed = model.importedFeed {
				Button("Open Shelf") {
					dismiss()
					onOpenFeed?(feed)
				}
			}
			if model.queueIsDraining || model.liveShelfResults.contains(where: {
				if case .pending = $0.outcome { return true }
				return false
			}) {
				Button("Continue in Background") {
					dismiss()
				}
			} else {
				Button("Done") {
					dismiss()
				}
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
