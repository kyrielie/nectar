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
			.alert("Edit Shelf URL", isPresented: $model.isEditingURL) {
				editURLAlertActions
			} message: {
				Text("Changing this URL keeps all existing works and reading progress on this shelf.")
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
				Text("This shelf will be removed from your library. Any works not on other shelves will remain in your library under Orphaned Works.")
			}
	}

	private var inspectorForm: some View {
		Form {
			headerSection
			organizationSection
			sortOrderSection
			sourceSection
			if model.feed.isAO3SearchResultsFeed {
				ao3PagesSection
			}
			detailsAndDeleteSection
		}
		.surfacePaletteListBackground()
	}

	private var iconPickerSheet: some View {
		ShelfIconPickerView(
			selectedIcon: Binding(
				get: { model.customIcon },
				set: { model.updateCustomIcon($0) }
			),
			supportsAO3Mark: true,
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
	private var editURLAlertActions: some View {
		TextField("URL", text: $model.editedURLString)
			.textInputAutocapitalization(.never)
			.autocorrectionDisabled()
		Button("Cancel", role: .cancel) {
			model.editedURLString = model.feed.url
		}
		Button("Save") {
			model.commitEditedURL()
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

	private var headerSection: some View {
		Section {
			HStack {
				Spacer()
				Button {
					isShowingIconPicker = true
				} label: {
					ZStack(alignment: .bottomTrailing) {
						ShelfIconPreview(icon: model.customIcon, fallback: model.defaultPreviewIcon)
							.frame(width: 56, height: 56)
							.background(Color.secondary.opacity(0.12))
							.clipShape(RoundedRectangle(cornerRadius: 12))
						Image(systemName: "pencil.circle.fill")
							.font(.title3)
							.foregroundStyle(.tint)
							.background(Circle().fill(surfaceObserver?.settingsBackground ?? Color(uiColor: .systemBackground)))
							.offset(x: 4, y: 4)
					}
				}
				.buttonStyle(.plain)
				Spacer()
			}
			.listRowBackground(Color.clear)

			TextField("Shelf Name", text: $model.name)
				.onSubmit {
					model.commitNameIfChanged()
				}
				.surfacePaletteRowBackground()
		}
	}

	private var organizationSection: some View {
		Section("Organization") {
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
		}
		.surfacePaletteRowBackground()
	}

	private var containerDisplayName: String {
		if let folder = model.selectedContainer as? Folder {
			return folder.nameForDisplay
		}
		return FolderRowLabel.topLevel(accountName: model.feed.account?.nameForDisplay ?? "Library")
	}

	private var sortOrderSection: some View {
		Section("Timeline Sort Order") {
			Picker("Sort Mode", selection: $model.usesCustomSort) {
				Text("Global Default (\(AppDefaults.shared.timelineSortField.displayName))").tag(false)
				Text("Custom").tag(true)
			}
			.onChange(of: model.usesCustomSort) { _ in
				model.applySortSelection()
			}

			if model.usesCustomSort {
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
			}
		}
		.surfacePaletteRowBackground()
	}

	@ViewBuilder
	private var sourceSection: some View {
		if model.feed.isManualImportShelf {
			Section("Source & Updates") {
				Text("Manual shelf. Works are added via Add Links or moved from other shelves and don't refresh automatically.")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.surfacePaletteRowBackground()
		} else {
			Section("Source & Updates") {
				VStack(alignment: .leading, spacing: 4) {
					Text("Address")
						.font(.caption)
						.foregroundStyle(.secondary)
					Text(model.feed.url)
						.font(.footnote)
						.textSelection(.enabled)
				}
				.contextMenu {
					Button("Copy Link") {
						UIPasteboard.general.string = model.feed.url
					}
				}

				Button("Edit URL…") {
					model.editedURLString = model.feed.url
					model.isEditingURL = true
				}

				if let browserURL = model.openInBrowserURL {
					Button(AO3Link.isAO3Host(browserURL) ? "Open on AO3" : "Open in Browser") {
						let presenter = model.coordinator?.rootSplitViewController.topmostPresentedViewController
						InAppLinkRouter.open(browserURL, from: presenter, mode: .respectSetting, tryUniversalLinks: true)
					}
				}

				Button {
					Task {
						await model.refreshNow()
					}
				} label: {
					HStack {
						Text("Refresh Shelf Now")
						Spacer()
						if model.isRefreshing {
							ProgressView()
						}
					}
				}
				.disabled(model.isRefreshing)

				Toggle(
					"Notify About New Works",
					isOn: Binding(
						get: { model.notificationsEnabled },
						set: { model.setNotificationsEnabled($0) }
					)
				)
			}
			.surfacePaletteRowBackground()
		}
	}

	private var ao3PagesSection: some View {
		Section {
			if model.fetchedAO3Pages.isEmpty {
				Text("Fetched: none yet")
					.font(.subheadline)
					.foregroundStyle(.secondary)
			} else {
				let list = model.fetchedAO3Pages.map(String.init).joined(separator: ", ")
				let suffix = model.totalAO3Pages.map { " (\($0) pages total)" } ?? ""
				Text("Fetched: \(list)\(suffix)")
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}

			HStack {
				TextField("Page", text: $model.ao3PageInput)
					.keyboardType(.numberPad)
					.textFieldStyle(.roundedBorder)
					.frame(width: 72)
					.onChange(of: model.ao3PageInput) { _ in
						model.ao3PageError = nil
					}
				Button("Fetch") {
					model.fetchAO3Page()
				}
				.disabled(model.isFetchingAO3Page || (Int(model.ao3PageInput) ?? 0) <= 0)
				if model.isFetchingAO3Page {
					ProgressView()
				}
			}

			if let error = model.ao3PageError {
				Text(error)
					.font(.footnote)
					.foregroundStyle(.red)
			}
		} header: {
			Text("AO3 Pages")
		} footer: {
			Text("Fetched pages are additive. Refetching a page adds any new works and never removes existing ones.")
		}
		.surfacePaletteRowBackground()
	}

	private var detailsAndDeleteSection: some View {
		Section("Details") {
			LabeledContent("Type", value: model.shelfTypeDisplayName)
			if let workCount = model.workCount {
				LabeledContent("Works", value: "\(workCount)")
			}
			if let lastCheck = model.feed.lastCheckDate {
				LabeledContent("Last Checked", value: lastCheck.formatted(date: .abbreviated, time: .shortened))
			}
			if let status = model.feed.lastResponseCode {
				LabeledContent("Last HTTP Status", value: "\(status)")
			}

			Button("Delete Shelf", role: .destructive) {
				model.prepareDelete()
			}
		}
		.surfacePaletteRowBackground()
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
