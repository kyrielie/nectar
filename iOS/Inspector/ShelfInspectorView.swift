//
//  ShelfInspectorView.swift
//  Nectar
//

import SwiftUI
import Account
import AO3Kit
import Images
import SafariServices

final class ShelfInspectorHostingController: UIHostingController<AnyView> {}

struct ShelfInspectorView: View {

	static func makeHostingController(feed: Feed, coordinator: SceneCoordinator?) -> ShelfInspectorHostingController {
		let hostingController = ShelfInspectorHostingController(rootView: AnyView(EmptyView()))
		let observer = SurfacePaletteObserver(traitCollection: hostingController.traitCollection)
		let rootView = NavigationStack {
			ShelfInspectorView(feed: feed, coordinator: coordinator)
		}
		.surfacePaletteAware(observer: observer)
		hostingController.rootView = AnyView(rootView)
		hostingController.modalPresentationStyle = .formSheet
		hostingController.observeTraits([.userInterfaceStyle]) { (vc: ShelfInspectorHostingController, previous: UITraitCollection) in
			guard vc.traitCollection.userInterfaceStyle != previous.userInterfaceStyle else { return }
			observer.refresh(for: vc.traitCollection)
		}
		return hostingController
	}

	@StateObject private var model: ShelfInspectorViewModel
	@Environment(\.dismiss) private var dismiss
	@Environment(\.surfacePaletteObserver) private var surfaceObserver

	@State private var isShowingIconPicker = false
	@State private var isShowingFolderPicker = false
	@State private var didCopyURL = false

	init(feed: Feed, coordinator: SceneCoordinator?) {
		_model = StateObject(wrappedValue: ShelfInspectorViewModel(feed: feed, coordinator: coordinator))
	}

	var body: some View {
		inspectorForm
			.navigationTitle(model.name.isEmpty ? model.feed.nameForDisplay : model.name)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") {
						model.commitNameIfChanged()
						dismiss()
					}
				}
			}
			.onAppear {
				model.onAppear()
			}
			.onDisappear {
				model.commitNameIfChanged()
			}
			.sheet(isPresented: $isShowingIconPicker) {
				iconPickerSheet
			}
			.sheet(isPresented: $isShowingFolderPicker) {
				folderPickerSheet
			}
			.sheet(isPresented: $model.isEditingURL) {
				EditShelfURLSheet(model: model)
			}
			.alert("Notifications Disabled", isPresented: $model.showNotificationDeniedAlert) {
				notificationDeniedActions
			} message: {
				Text("Enable notifications for Nectar in Settings to be notified about new works.")
			}
			.alert("AO3 Needs Verification", isPresented: $model.showAO3ChallengeAlert) {
				Button("Not Now", role: .cancel) {}
				Button("Verify") {
					model.solveAO3Challenge()
				}
			} message: {
				Text("AO3 needs you to verify you're not a bot before this page can load. Verify now?")
			}
			.confirmationDialog(
				"Delete Shelf?",
				isPresented: $model.isShowingDeleteConfirm,
				titleVisibility: .visible
			) {
				deleteConfirmActions
			} message: {
				Text("This shelf will be removed from your library. Any works not on other shelves will remain in your library under Unshelved Works.")
			}
	}

	private var inspectorForm: some View {
		Form {
			heroHeaderSection
			quickActionSection
			if model.isRateLimited, let resumeDate = model.rateLimitResumeDate {
				rateLimitBannerSection(resumeDate: resumeDate)
			}
			organizationAndSortSection
			if model.isAO3ListingShelf {
				ao3PagesSection
			}
			sourceSection
			diagnosticsSection
			dangerZoneSection
		}
		.surfacePaletteListBackground()
	}

	private var iconPickerSheet: some View {
		ShelfIconPickerView(
			selectedIcon: Binding(
				get: { model.customIcon },
				set: { model.updateCustomIcon($0) }
			),
			supportsAO3Mark: model.isAO3ListingShelf,
			fallbackIcon: model.defaultPreviewIcon
		)
	}

	@ViewBuilder
	private var folderPickerSheet: some View {
		if let account = model.feed.account {
			FolderPickerSheetView(
				account: account,
				maxSelectableDepth: 3,
				selectedContainer: Binding(
					get: { model.selectedContainer ?? account },
					set: { chosen in
						if let chosen {
							model.move(to: chosen)
						}
					}
				)
			)
		}
	}

	@ViewBuilder
	private var notificationDeniedActions: some View {
		Button("Open Settings") {
			if let url = URL(string: UIApplication.openSettingsURLString) {
				UIApplication.shared.open(url)
			}
		}
		Button("Cancel", role: .cancel) {}
	}

	@ViewBuilder
	private var deleteConfirmActions: some View {
		Button("Delete Shelf", role: .destructive) {
			model.confirmDelete {
				dismiss()
			}
		}
		Button("Cancel", role: .cancel) {}
	}

	// MARK: - Hero Header

	private var heroHeaderSection: some View {
		Section {
			VStack(spacing: 10) {
				Button {
					isShowingIconPicker = true
				} label: {
					ZStack(alignment: .bottomTrailing) {
						ShelfIconPreview(icon: model.customIcon, fallback: model.defaultPreviewIcon)
							.frame(width: 68, height: 68)
							.background(surfaceObserver?.settingsCellBackground ?? Color(uiColor: .secondarySystemGroupedBackground))
							.clipShape(RoundedRectangle(cornerRadius: 16))
						Image(systemName: "pencil.circle.fill")
							.font(.title3)
							.foregroundStyle(.tint)
							.background(Circle().fill(surfaceObserver?.settingsBackground ?? Color(uiColor: .systemGroupedBackground)))
							.offset(x: 4, y: 4)
					}
				}
				.buttonStyle(.plain)

				TextField("Shelf Name", text: $model.name)
					.font(.title3.weight(.bold))
					.multilineTextAlignment(.center)
					.onSubmit {
						model.commitNameIfChanged()
					}

				HStack(spacing: 6) {
					Text(model.shelfTypeDisplayName)
						.font(.caption.weight(.semibold))
						.foregroundStyle(.secondary)
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
						.background(Color.secondary.opacity(0.12))
						.clipShape(Capsule())

					if let workCount = model.workCount {
						Text("\(workCount) \(workCount == 1 ? "Work" : "Works")")
							.font(.caption.weight(.semibold))
							.foregroundStyle(.secondary)
							.padding(.horizontal, 10)
							.padding(.vertical, 4)
							.background(Color.secondary.opacity(0.12))
							.clipShape(Capsule())
					}
				}
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 4)
			.listRowBackground(Color.clear)
		}
	}

	// MARK: - Quick Actions

	@ViewBuilder
	private var quickActionSection: some View {
		if !model.feed.isManualImportShelf {
			Section {
				HStack(spacing: 10) {
					if model.isRSSOrAtomShelf {
						quickActionTile(
							title: model.isRefreshing ? "Refreshing..." : "Refresh",
							systemImage: "arrow.clockwise",
							isDisabled: model.isRefreshing
						) {
							Task {
								await model.refreshNow()
							}
						}
					}

					if let browserURL = model.openInBrowserURL {
						quickActionTile(
							title: AO3Link.isAO3Host(browserURL) ? "Open on AO3" : "Open Web",
							systemImage: "safari",
							isDisabled: false
						) {
							let presenter = model.coordinator?.rootSplitViewController.topmostPresentedViewController
							InAppLinkRouter.open(browserURL, from: presenter, mode: .respectSetting, tryUniversalLinks: true)
						}
					}

					quickActionTile(
						title: didCopyURL ? "Copied" : "Copy URL",
						systemImage: didCopyURL ? "checkmark" : "doc.on.doc",
						isDisabled: false
					) {
						UIPasteboard.general.string = model.feed.url
						Haptics.notification(.success)
						didCopyURL = true
						Task { @MainActor in
							try? await Task.sleep(nanoseconds: 1_500_000_000)
							didCopyURL = false
						}
					}
				}
				.listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
				.listRowBackground(Color.clear)
			} footer: {
				if let refreshError = model.refreshError {
					Text(refreshError)
						.font(.footnote)
						.foregroundStyle(.red)
				}
			}
		}
	}

	private func quickActionTile(
		title: String,
		systemImage: String,
		isDisabled: Bool,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			VStack(spacing: 6) {
				Image(systemName: systemImage)
					.font(.body.weight(.semibold))
				Text(title)
					.font(.caption.weight(.semibold))
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 12)
			.background(surfaceObserver?.settingsCellBackground ?? Color(uiColor: .secondarySystemGroupedBackground))
			.clipShape(RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
		.foregroundStyle(.tint)
		.disabled(isDisabled)
		.opacity(isDisabled ? 0.5 : 1)
	}

	// MARK: - Rate Limit Banner

	private func rateLimitBannerSection(resumeDate: Date) -> some View {
		Section {
			VStack(alignment: .leading, spacing: 3) {
				Text("AO3 Rate Limit Active (HTTP 429)")
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.orange)
				Text("Cooldown ends at \(resumeDate.formatted(date: .omitted, time: .shortened)). Page fetching will resume after cooldown.")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.padding(.vertical, 2)
		}
		.listRowBackground(Color.orange.opacity(0.12))
	}

	// MARK: - Organization & Display

	private var organizationAndSortSection: some View {
		Section("Organization & Display") {
			Button {
				isShowingFolderPicker = true
			} label: {
				HStack {
					Text("Folder")
						.foregroundStyle(.primary)
					Spacer()
					Text(containerDisplayName)
						.foregroundStyle(.secondary)
					Image(systemName: "chevron.right")
						.font(.caption)
						.foregroundStyle(.tertiary)
				}
			}

			VStack(alignment: .leading, spacing: 8) {
				Text("Timeline Sort")
					.font(.body)

				Picker("Timeline Sort", selection: $model.sortMode) {
					if model.supportsURLInferredSort {
						Text("From URL").tag(Feed.TimelineSortMode.fromURL)
					}
					Text("Global").tag(Feed.TimelineSortMode.global)
					Text("Custom").tag(Feed.TimelineSortMode.custom)
				}
				.pickerStyle(.segmented)
				.onChange(of: model.sortMode) { _ in
					model.applySortSelection()
				}
			}
			.padding(.vertical, 2)

			if model.sortMode == .custom {
				Picker("Sort By", selection: $model.sortField) {
					ForEach(ArticleSorter.SortField.allCases, id: \.self) { field in
						Text(field.displayName).tag(field)
					}
				}
				.onChange(of: model.sortField) { _ in
					model.applySortSelection()
				}

				Picker("Order", selection: $model.sortDirection) {
					Text(model.sortField.descendingLabel).tag(ComparisonResult.orderedDescending)
					Text(model.sortField.ascendingLabel).tag(ComparisonResult.orderedAscending)
				}
				.onChange(of: model.sortDirection) { _ in
					model.applySortSelection()
				}
			} else {
				Text(model.resolvedSortSummary)
					.font(.subheadline.weight(.medium))
					.foregroundStyle(model.sortMode == .fromURL ? Color.accentColor : Color.secondary)
			}
		}
		.surfacePaletteRowBackground()
	}

	private var containerDisplayName: String {
		if let folder = model.selectedContainer as? Folder {
			return folder.nameForDisplay
		}
		return FolderRowLabel.topLevel(accountName: model.feed.account?.nameForDisplay ?? "Library")
	}

	// MARK: - AO3 Pages

	private var ao3PagesSection: some View {
		Section {
			LabeledContent("Fetched", value: model.formattedFetchedPages)

			HStack(spacing: 10) {
				TextField("1-5000", text: $model.ao3PageInput)
					.keyboardType(.numberPad)
					.textFieldStyle(.roundedBorder)
					.frame(width: 86)
					.onChange(of: model.ao3PageInput) { _ in
						model.ao3PageError = nil
					}

				Button {
					model.fetchAO3Page()
				} label: {
					HStack {
						Spacer()
						if model.isFetchingAO3Page {
							ProgressView()
						} else {
							Text("Fetch Page")
								.fontWeight(.semibold)
						}
						Spacer()
					}
				}
				.buttonStyle(.borderedProminent)
				.disabled(model.isFetchingAO3Page || model.isRateLimited || (Int(model.ao3PageInput) ?? 0) <= 0)
			}

			if let error = model.ao3PageError {
				Text(error)
					.font(.footnote)
					.foregroundStyle(.red)
			}
		} header: {
			Text("AO3 Pages")
		} footer: {
			Text("Fetching a page is additive and never removes existing works. Fetch page 1 to check for newly posted works, or enter any page up to 5,000.")
		}
		.surfacePaletteRowBackground()
	}

	// MARK: - Source

	@ViewBuilder
	private var sourceSection: some View {
		if model.feed.isManualImportShelf {
			Section("Source") {
				Text("Manual shelf. Works are added via Add Links or moved from other shelves and do not auto-refresh.")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.surfacePaletteRowBackground()
		} else {
			Section(model.isRSSOrAtomShelf ? "Source & Notifications" : "Source") {
				Text(model.feed.url)
					.font(.system(.footnote, design: .monospaced))
					.foregroundStyle(.secondary)
					.textSelection(.enabled)

				Button {
					model.editedURLString = model.feed.url
					model.isEditingURL = true
				} label: {
					HStack {
						Text("Edit Shelf URL...")
						Spacer()
						Image(systemName: "chevron.right")
							.font(.caption)
							.foregroundStyle(.tertiary)
					}
				}

				if model.isRSSOrAtomShelf {
					Toggle(
						"Notify About New Works",
						isOn: Binding(
							get: { model.notificationsEnabled },
							set: { model.setNotificationsEnabled($0) }
						)
					)
				}
			}
			.surfacePaletteRowBackground()
		}
	}

	// MARK: - Diagnostics & Danger Zone

	private var diagnosticsSection: some View {
		Section("Diagnostics") {
			LabeledContent("Type", value: model.shelfTypeDisplayName)
			if let workCount = model.workCount {
				LabeledContent("Works", value: "\(workCount)")
			}
			if let lastDate = model.feed.lastCheckDate, !model.feed.isManualImportShelf {
				let label = model.isAO3ListingShelf ? "Last Fetched" : "Last Checked"
				LabeledContent(label, value: lastDate.formatted(date: .abbreviated, time: .shortened))
			}
			if let statusText = model.formattedLastHTTPStatus {
				LabeledContent("Last HTTP Status", value: statusText)
			}
		}
		.surfacePaletteRowBackground()
	}

	private var dangerZoneSection: some View {
		Section {
			Button("Delete Shelf", role: .destructive) {
				model.prepareDelete()
			}
			.frame(maxWidth: .infinity, alignment: .center)
		}
		.surfacePaletteRowBackground()
	}
}

// MARK: - Dedicated Edit Shelf URL Sheet

private struct EditShelfURLSheet: View {
	@ObservedObject var model: ShelfInspectorViewModel
	@Environment(\.dismiss) private var dismiss

	private var validation: ShelfInspectorViewModel.URLValidationResult {
		model.validateURL(model.editedURLString)
	}

	private var canSave: Bool {
		validation.isValid && model.editedURLString.trimmingCharacters(in: .whitespacesAndNewlines) != model.feed.url
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					TextEditor(text: $model.editedURLString)
						.font(.system(.footnote, design: .monospaced))
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.frame(minHeight: 110)

					HStack {
						if let error = validation.errorMessage {
							Text(error)
								.font(.caption)
								.foregroundStyle(.red)
						} else {
							Text("Valid URL")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
						Spacer()
						if validation.isAO3Host {
							Text("\(validation.utf8ByteCount.formatted()) / \(AO3FilterURLLength.limit.formatted()) bytes")
								.font(.caption)
								.foregroundStyle(validation.utf8ByteCount > AO3FilterURLLength.limit ? .red : .secondary)
						}
					}

					if let sortLabel = validation.detectedSortLabel {
						LabeledContent("URL Sort Order", value: sortLabel)
							.font(.subheadline)
					}
				} footer: {
					Text("Changing this URL keeps all existing works and reading progress on this shelf.")
				}
				.surfacePaletteRowBackground()
			}
			.surfacePaletteListBackground()
			.navigationTitle("Edit Shelf URL")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") {
						model.editedURLString = model.feed.url
						dismiss()
					}
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save") {
						model.commitEditedURL()
						dismiss()
					}
					.disabled(!canSave)
				}
			}
		}
		.surfacePaletteModalSheet()
	}
}

private struct ShelfIconPreview: View {
	let icon: CustomIcon?
	let fallback: IconImage?

	var body: some View {
		if let icon, let rendered = CustomIconRenderer.iconImage(for: icon) {
			Image(uiImage: rendered.image)
				.resizable()
				.scaledToFit()
				.padding(10)
		} else if let fallback {
			if fallback.isSymbol {
				Image(uiImage: fallback.image.withRenderingMode(.alwaysTemplate))
					.resizable()
					.scaledToFit()
					.foregroundStyle(Color(fallback.preferredColor ?? Assets.Colors.secondaryAccent))
					.padding(10)
			} else {
				Image(uiImage: fallback.image)
					.resizable()
					.scaledToFit()
					.padding(10)
			}
		} else {
			Image(systemName: "books.vertical")
				.font(.title2)
				.foregroundStyle(.secondary)
		}
	}
}
