//
//  SettingsView.swift
//  NetNewsWire-iOS
//
//  Root SwiftUI Settings shell replacing `SettingsViewController` and `Settings.storyboard`.
//

import SwiftUI
import UIKit
import Account
import ActivityLog
import Articles
import BackupRestore
import ErrorLog

enum SettingsDestination: Hashable {
	case ao3Account
	case ao3WorksNeedingAttention
	case tagBlocklist
	case timelineLayout
	case articleTheme
	case toolbars
	case fullScreenReading
	case allHighlights
	case annotations
	case textReplacement
	case readingTime
	case readingStats
	case activityHistory
	case colorPalette
	case accentColor
	case widgets
	case errorLog
	case currentActivity
	case activityLog
	case accountStats
	case libraryCleanup
	case dinosaurs
	case automaticBackups
	case historyPrivacy
	case about
}

final class SettingsHostingController: UIHostingController<AnyView> {}

@MainActor final class SettingsActionCoordinator: NSObject, ObservableObject, UIDocumentPickerDelegate {

	enum AccountExportKind {
		case opml
		case articlesCSV
		case articlesSQLite
		case annotationsCSV
	}

	weak var hostingController: UIViewController?
	weak var presentingParentController: UIViewController?

	@Published var isTransferFormatDialogPresented = false
	@Published var isAO3WorkLinkImportDialogPresented = false
	@Published var isExportArticlesFormatDialogPresented = false
	@Published var isExportingBackup = false
	@Published var accountPickerKind: AccountExportKind?
	@Published var errorAlert: (title: String, message: String)?

	private var pendingArticlesAccount: Account?
	private var pendingExportCleanupURL: URL?

	init(presentingParentController: UIViewController?) {
		self.presentingParentController = presentingParentController
		super.init()
	}

	var currentWorkForTextReplacementOverride: (bookKey: String, title: String)? {
		guard let rootSplit = presentingParentController as? RootSplitViewController,
			  let article = rootSplit.coordinator.currentArticleViewController?.article else {
			return nil
		}
		return (bookKey: article.bookKey, title: article.title ?? "")
	}

	func importOPML() {
		guard let host = hostingController else { return }
		OPMLImportCoordinator.begin(presentingController: host, sourceView: host.view, sourceRect: host.view.bounds)
	}

	func beginExportOPML() {
		let accounts = AccountManager.shared.sortedAccounts
		if accounts.count == 1, let first = accounts.first {
			exportOPMLDocumentPicker(for: first)
		} else {
			accountPickerKind = .opml
		}
	}

	func beginExportArticles() {
		let accounts = AccountManager.shared.sortedAccounts
		if accounts.count == 1, let first = accounts.first {
			pendingArticlesAccount = first
			isExportArticlesFormatDialogPresented = true
		} else {
			accountPickerKind = .articlesCSV
		}
	}

	func beginExportAnnotationsCSV() {
		let accounts = AccountManager.shared.sortedAccounts
		if accounts.count == 1, let first = accounts.first {
			exportAnnotationsCSVDocumentPicker(for: first)
		} else {
			accountPickerKind = .annotationsCSV
		}
	}

	func beginExportAnnotationsSQLite() {
		let accounts = AccountManager.shared.sortedAccounts
		if accounts.count == 1, let first = accounts.first {
			exportArticlesSQLiteDocumentPicker(for: first)
		} else {
			accountPickerKind = .articlesSQLite
		}
	}

	func handleAccountSelected(_ account: Account, for kind: AccountExportKind) {
		switch kind {
		case .opml:
			exportOPMLDocumentPicker(for: account)
		case .articlesCSV:
			pendingArticlesAccount = account
			isExportArticlesFormatDialogPresented = true
		case .articlesSQLite:
			exportArticlesSQLiteDocumentPicker(for: account)
		case .annotationsCSV:
			exportAnnotationsCSVDocumentPicker(for: account)
		}
	}

	func exportPendingArticlesCSV() {
		guard let account = pendingArticlesAccount else { return }
		exportArticlesCSVDocumentPicker(for: account)
	}

	func exportPendingArticlesSQLite() {
		guard let account = pendingArticlesAccount else { return }
		exportArticlesSQLiteDocumentPicker(for: account)
	}

	func exportBackup() {
		guard !isExportingBackup else { return }
		isExportingBackup = true
		let includeSettings = BackupManager.settingsStore.eligibleKeys.contains { BackupManager.settingsStore.object(forKey: $0) != nil }
		Task {
			defer { isExportingBackup = false }
			do {
				let zipURL = try await ActivityLog.shared.logActivity(owner: .app, kind: .exportBackup) {
					try await BackupManager.exportBackup(includeSettings: includeSettings)
				}
				Haptics.notification(.success)
				presentDocumentPicker(for: zipURL, cleanupURL: zipURL.deletingLastPathComponent())
			} catch {
				Haptics.notification(.error)
				ErrorLogNotification.post(sourceName: "Backup", sourceID: .backupRestore, operation: "Exporting backup", error: error)
				errorAlert = (title: "Backup Error", message: error.localizedDescription)
			}
		}
	}

	func restoreBackup() {
		guard let host = hostingController else { return }
		BackupRestoreCoordinator.begin(presentingController: host, sourceView: host.view, sourceRect: host.view.bounds)
	}

	func presentGuide() {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		host.dismiss(animated: true) {
			GuideTourCoordinator.shared.start(from: rootSplit)
		}
	}

	func dismissAndDiscloseDinosaur(_ dinosaur: DinosaurRow) {
		guard let host = hostingController else { return }
		host.dismiss(animated: true) { [weak presentingParentController] in
			if let rootSplit = presentingParentController as? RootSplitViewController {
				rootSplit.coordinator.discloseFeed(dinosaur.feed, animations: [.scroll, .navigation])
			}
		}
	}

	func openOrphanedWorksShelf() {
		guard let host = hostingController,
			  let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		let coordinator = rootSplit.coordinator
		host.dismiss(animated: true) {
			coordinator?.openOrphanedWorksShelf()
		}
	}

	func openArticleFromSettings(articleID: String, accountID: String) {
		guard let host = hostingController,
			  let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		let coordinator = rootSplit.coordinator
		let preferredAccount = AccountManager.shared.existingAccount(accountID: accountID)
		host.dismiss(animated: true) {
			Task { @MainActor in
				if let preferredAccount,
				   await coordinator?.selectArticleDirectly(articleID, account: preferredAccount) == true {
					return
				}
				for account in AccountManager.shared.activeAccounts where account.accountID != preferredAccount?.accountID {
					if await coordinator?.selectArticleDirectly(articleID, account: account) == true {
						return
					}
				}
			}
		}
	}

	func openAnnotationFromSettings(articleID: String, annotationID: String, accountID: String) {
		guard let host = hostingController,
			  let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		let coordinator = rootSplit.coordinator
		let preferredAccount = AccountManager.shared.existingAccount(accountID: accountID)
		host.dismiss(animated: true) {
			Task { @MainActor in
				if let preferredAccount,
				   await coordinator?.openArticleAndNavigateToAnnotation(
					articleID: articleID,
					annotationID: annotationID,
					account: preferredAccount
				   ) == true {
					return
				}
				for account in AccountManager.shared.activeAccounts where account.accountID != preferredAccount?.accountID {
					if await coordinator?.openArticleAndNavigateToAnnotation(
						articleID: articleID,
						annotationID: annotationID,
						account: account
					) == true {
						return
					}
				}
			}
		}
	}

	func runSearchFromSettings(query: String, filterSummary: String?) {
		guard let host = hostingController,
			  let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		let coordinator = rootSplit.coordinator
		let scope = ActivityHistoryRowAction.searchScope(for: filterSummary)
		host.dismiss(animated: true) {
			coordinator?.showSearch(query: query, scope: scope)
		}
	}

	func showHiddenWorksTimeline() {
		guard let host = hostingController,
			  let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		let coordinator = rootSplit.coordinator
		host.dismiss(animated: true) {
			coordinator?.showHiddenWorksTimeline()
		}
	}

	func navigateToAnnotationFromSettings(_ annotation: Annotation, account: Account) {
		guard let host = hostingController,
			  let rootSplit = presentingParentController as? RootSplitViewController else {
			return
		}
		let coordinator = rootSplit.coordinator
		host.dismiss(animated: true) {
			Task {
				let alreadyOpen = coordinator?.currentArticleViewController?.article?.articleID == annotation.articleID
				if !alreadyOpen {
					let selected = await coordinator?.selectArticleDirectly(annotation.articleID, account: account) ?? false
					guard selected else { return }
				}
				coordinator?.currentArticleViewController?.navigateToAnnotation(
					annotation,
					account: account,
					popAfterNavigating: false,
					waitForPageLoad: !alreadyOpen
				)
			}
		}
	}

	func revertAnnotationDOMIfCurrentlyOpen(_ annotation: Annotation) {
		guard let rootSplit = presentingParentController as? RootSplitViewController else { return }
		rootSplit.coordinator?.currentArticleViewController?.revertAnnotationDOMIfCurrentlyOpen(annotation)
	}

	private func exportOPMLDocumentPicker(for account: Account) {
		let accountName = account.nameForDisplay.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespaces)
		let filename = "Subscriptions-\(accountName).opml"
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
		do {
			try account.logActivity(kind: .exportOPML, detail: filename) {
				let opmlString = OPMLExporter.OPMLString(with: account, title: filename)
				try opmlString.write(to: tempFile, atomically: true, encoding: .utf8)
			}
		} catch {
			ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting OPML", error: error)
			errorAlert = (title: "OPML Export Error", message: error.localizedDescription)
			return
		}
		presentDocumentPicker(for: tempFile, cleanupURL: tempFile)
	}

	private func exportArticlesCSVDocumentPicker(for account: Account) {
		let accountName = account.nameForDisplay.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespaces)
		let filename = "Articles-\(accountName).csv"
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
		Task {
			do {
				var articles = Set<Article>()
				for feed in account.flattenedFeeds() {
					articles.formUnion(await account.fetchArticlesAsync(.feed(feed)))
				}
				let articleArray = Array(articles)
				try await Task.detached(priority: .userInitiated) {
					let csvString = ArticleCSVExporter.CSVString(with: articleArray)
					try csvString.write(to: tempFile, atomically: true, encoding: .utf8)
				}.value
				presentDocumentPicker(for: tempFile, cleanupURL: tempFile)
			} catch {
				ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting articles CSV", error: error)
				errorAlert = (title: "CSV Export Error", message: error.localizedDescription)
			}
		}
	}

	private func exportArticlesSQLiteDocumentPicker(for account: Account) {
		let accountName = account.nameForDisplay.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespaces)
		let filename = "Articles-\(accountName).sqlite"
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
		try? FileManager.default.removeItem(at: tempFile)
		Task {
			do {
				try await account.exportArticlesSQLiteAsync(feedIDs: nil, toPath: tempFile.path)
				presentDocumentPicker(for: tempFile, cleanupURL: tempFile)
			} catch {
				try? FileManager.default.removeItem(at: tempFile)
				ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting articles SQLite", error: error)
				errorAlert = (title: "SQLite Export Error", message: error.localizedDescription)
			}
		}
	}

	private func exportAnnotationsCSVDocumentPicker(for account: Account) {
		let accountName = account.nameForDisplay.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespaces)
		let filename = "Highlights-\(accountName).csv"
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)

		Task {
			let annotations = await account.fetchAllAnnotations()
			let articleIDs = Set(annotations.map(\.articleID))
			let articles = await account.fetchArticlesAsync(.articleIDs(articleIDs))
			let articlesByID = Dictionary(uniqueKeysWithValues: articles.map { ($0.articleID, $0) })
			let rows = annotations.map { ($0, articlesByID[$0.articleID]) }

			do {
				try await Task.detached(priority: .userInitiated) {
					let csvString = AnnotationCSVExporter.CSVString(with: rows)
					try csvString.write(to: tempFile, atomically: true, encoding: .utf8)
				}.value
			} catch {
				try? FileManager.default.removeItem(at: tempFile)
				ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting highlights CSV", error: error)
				errorAlert = (title: "CSV Export Error", message: error.localizedDescription)
				return
			}
			presentDocumentPicker(for: tempFile, cleanupURL: tempFile)
		}
	}

	private func presentDocumentPicker(for url: URL, cleanupURL: URL? = nil) {
		guard let host = hostingController else {
			if let cleanupURL {
				try? FileManager.default.removeItem(at: cleanupURL)
			}
			return
		}
		cleanupPendingExportURL()
		pendingExportCleanupURL = cleanupURL
		let docPicker = UIDocumentPickerViewController(forExporting: [url])
		docPicker.delegate = self
		docPicker.modalPresentationStyle = .formSheet
		host.present(docPicker, animated: true)
	}

	private func cleanupPendingExportURL() {
		guard let url = pendingExportCleanupURL else { return }
		pendingExportCleanupURL = nil
		try? FileManager.default.removeItem(at: url)
	}

	nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
		Task { @MainActor in
			cleanupPendingExportURL()
		}
	}

	nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
		Task { @MainActor in
			cleanupPendingExportURL()
		}
	}
}

struct SettingsView: View {

	static func makeHostingController(presentingParentController: UIViewController?, scrollToArticlesSection: Bool = false) -> SettingsHostingController {
		let actions = SettingsActionCoordinator(presentingParentController: presentingParentController)
		let model = SettingsModel()
		let hostingController = SettingsHostingController(rootView: AnyView(EmptyView()))
		actions.hostingController = hostingController
		let observer = SurfacePaletteObserver(traitCollection: hostingController.traitCollection)
		let rootView = SettingsView(
			model: model,
			actions: actions,
			scrollToArticlesSection: scrollToArticlesSection,
			onDismiss: { [weak hostingController] in
				hostingController?.dismiss(animated: true)
			}
		)
		.surfacePaletteAware(observer: observer)
		hostingController.rootView = AnyView(rootView)
		hostingController.modalPresentationStyle = .formSheet
		hostingController.observeTraits([.userInterfaceStyle]) { (vc: SettingsHostingController, previous: UITraitCollection) in
			guard vc.traitCollection.userInterfaceStyle != previous.userInterfaceStyle else { return }
			observer.refresh(for: vc.traitCollection)
		}
		return hostingController
	}

	@ObservedObject var model: SettingsModel
	@ObservedObject var actions: SettingsActionCoordinator
	let scrollToArticlesSection: Bool
	let onDismiss: () -> Void

	@Environment(\.surfacePaletteObserver) private var paletteObserver
	@State private var path: [SettingsDestination] = []
	@State private var didScrollToArticles = false
	@State private var searchText = ""

	var body: some View {
		NavigationStack(path: $path) {
			ScrollViewReader { proxy in
				List {
					Group {
						if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
							timelineSection
							readingActivitySection
							readerSection
								.id("articles")
							appearanceSection
							ao3Section
							storageAndBackupSection
							importExportSection
							troubleshootingSection
							helpSection
							buildFooterSection
						} else {
							searchResultsSection
						}
					}
					.surfacePaletteRowBackground()
				}
				.listStyle(.insetGrouped)
				.surfacePaletteListBackground()
				.searchable(text: $searchText, prompt: Text("Search Settings", comment: "Search Settings prompt"))
				.overlay {
					if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
					   SettingsSearchIndex.results(for: searchText).isEmpty {
						EmptyStateView.search(text: searchText)
					}
				}
				.navigationTitle(Text("Settings", comment: "Settings navigation title"))
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						doneButton
					}
				}
				.onAppear {
					model.refresh()
					if scrollToArticlesSection && !didScrollToArticles {
						didScrollToArticles = true
						proxy.scrollTo("articles", anchor: .top)
					}
				}
			}
			.navigationDestination(for: SettingsDestination.self) { destination in
				destinationView(for: destination)
			}
			.confirmationDialog(
				NSLocalizedString("Transfer Format", comment: "Feed transfer format picker title"),
				isPresented: $actions.isTransferFormatDialogPresented,
				titleVisibility: .visible
			) {
				Button(NSLocalizedString("JSON", comment: "Feed transfer format")) {
					model.feedTransferFormat = .json
				}
				Button(NSLocalizedString("SQLite", comment: "Feed transfer format")) {
					model.feedTransferFormat = .sqlite
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
			} message: {
				Text("Affects only Ambrosia-paired shelves. Most shelves are unaffected.", comment: "Feed transfer format picker explanation")
			}
			.confirmationDialog(
				NSLocalizedString("Import AO3 Links in Works", comment: "Setting dialog title for importing AO3 work or series links tapped inside a work"),
				isPresented: $actions.isAO3WorkLinkImportDialogPresented,
				titleVisibility: .visible
			) {
				ForEach(AO3WorkLinkTapBehavior.allCases) { behavior in
					Button(behavior.localizedTitle) {
						model.ao3WorkLinkTapBehavior = behavior
					}
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
			} message: {
				Text("Choose how Nectar handles AO3 work and series links you tap inside a work.", comment: "Setting dialog explanation for importing AO3 work or series links")
			}
			.confirmationDialog(
				NSLocalizedString("Choose an export format", comment: "Export Format"),
				isPresented: $actions.isExportArticlesFormatDialogPresented,
				titleVisibility: .visible
			) {
				Button(NSLocalizedString("CSV", comment: "Export format")) {
					actions.exportPendingArticlesCSV()
				}
				Button(NSLocalizedString("SQLite", comment: "Export format")) {
					actions.exportPendingArticlesSQLite()
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
			}
			.confirmationDialog(
				NSLocalizedString("Choose an account to export", comment: "Export Account"),
				isPresented: Binding(
					get: { actions.accountPickerKind != nil },
					set: { if !$0 { actions.accountPickerKind = nil } }
				),
				titleVisibility: .visible
			) {
				if let kind = actions.accountPickerKind {
					ForEach(AccountManager.shared.sortedAccounts, id: \.accountID) { account in
						Button(account.nameForDisplay) {
							actions.accountPickerKind = nil
							actions.handleAccountSelected(account, for: kind)
						}
					}
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {
					actions.accountPickerKind = nil
				}
			}
			.alert(
				actions.errorAlert?.title ?? "",
				isPresented: Binding(
					get: { actions.errorAlert != nil },
					set: { if !$0 { actions.errorAlert = nil } }
				)
			) {
				Button(NSLocalizedString("OK", comment: "OK button"), role: .cancel) {}
			} message: {
				Text(actions.errorAlert?.message ?? "")
			}
		}
	}

	// MARK: - Sections

	@ViewBuilder
	private var doneButton: some View {
		if #available(iOS 26, *) {
			Button(NSLocalizedString("Done", comment: "Done button"), systemImage: "checkmark") {
				onDismiss()
			}
		} else {
			Button(NSLocalizedString("Done", comment: "Done button")) {
				onDismiss()
			}
		}
	}

	private var searchResultsSection: some View {
		let results = SettingsSearchIndex.results(for: searchText)
		return Section {
			ForEach(results) { item in
				if let destination = item.destination {
					NavigationLink(value: destination) {
						searchResultLabel(for: item)
					}
				} else if let dialogAction = item.dialogAction {
					Button {
						switch dialogAction {
						case .importAO3LinksInWorks:
							actions.isAO3WorkLinkImportDialogPresented = true
						case .transferFormat:
							actions.isTransferFormatDialogPresented = true
						}
					} label: {
						searchResultLabel(for: item)
					}
				}
			}
		}
	}

	private func searchResultLabel(for item: SettingsSearchItem) -> some View {
		Label {
			VStack(alignment: .leading, spacing: 2) {
				Text(item.title)
					.foregroundStyle(.primary)
				HStack(spacing: 4) {
					ForEach(Array(item.breadcrumb.enumerated()), id: \.offset) { index, crumb in
						if index > 0 {
							Image(systemName: "arrow.forward")
								.font(.caption2)
						}
						Text(crumb)
					}
				}
				.font(.footnote)
				.foregroundStyle(.secondary)
			}
		} icon: {
			SettingsIconBadge(systemImage: item.systemImage, color: item.badgeColor)
		}
	}

	private var ao3Section: some View {
		Section {
			NavigationLink(value: SettingsDestination.ao3Account) {
				LabeledContent {
					Text(model.ao3StatusText)
						.foregroundStyle(model.ao3HasSessionEnded || model.ao3HasActiveRateLimit ? Color.orange : Color.secondary)
				} label: {
					Label {
						Text(NSLocalizedString("Archive of Our Own Account", comment: "AO3 account row"))
					} icon: {
						SettingsIconBadge(systemImage: "person.crop.circle.fill", color: .red)
					}
				}
			}
		} header: {
			Text("Archive of Our Own", comment: "AO3 section header")
		}
	}

	private var importExportSection: some View {
		Section {
			Button {
				actions.importOPML()
			} label: {
				Label {
					Text("Import OPML File", comment: "Import OPML File")
						.foregroundStyle(.primary)
				} icon: {
					SettingsIconBadge(systemImage: "square.and.arrow.down.fill", color: .blue)
				}
			}

			Button {
				actions.beginExportOPML()
			} label: {
				Label {
					Text("Export OPML File", comment: "Export OPML File")
						.foregroundStyle(.primary)
				} icon: {
					SettingsIconBadge(systemImage: "square.and.arrow.up.fill", color: .teal)
				}
			}

			Button {
				actions.beginExportArticles()
			} label: {
				Label {
					Text("Export Library", comment: "Export Library")
						.foregroundStyle(.primary)
				} icon: {
					SettingsIconBadge(systemImage: "tray.and.arrow.up.fill", color: .indigo)
				}
			}

			SettingsDialogRow(
				title: NSLocalizedString("Transfer Format", comment: "Transfer Format"),
				value: model.feedTransferFormatText,
				systemImage: "arrow.left.arrow.right",
				badgeColor: .purple
			) {
				actions.isTransferFormatDialogPresented = true
			}
		} header: {
			Text("Import & Export", comment: "Import & Export section header")
		}
	}

	private var timelineSection: some View {
		Section {
			Picker(selection: $model.timelineSortField) {
				ForEach(ArticleSorter.SortField.allCases, id: \.self) { field in
					Text(field.displayName).tag(field)
				}
			} label: {
				Label {
					Text(NSLocalizedString("Sort By", comment: "Sort By"))
				} icon: {
					SettingsIconBadge(systemImage: "arrow.up.arrow.down", color: .blue)
				}
			}

			Picker(selection: $model.timelineSortDirection) {
				ForEach(model.sortDirectionOptions, id: \.direction) { option in
					Text(option.label).tag(option.direction)
				}
			} label: {
				Label {
					Text(NSLocalizedString("Order", comment: "Order"))
				} icon: {
					SettingsIconBadge(systemImage: "line.3.horizontal.decrease", color: .cyan)
				}
			}

			NavigationLink(value: SettingsDestination.timelineLayout) {
				Label {
					Text("Timeline Layout", comment: "Timeline Layout")
				} icon: {
					SettingsIconBadge(systemImage: "list.bullet.rectangle.fill", color: .indigo)
				}
			}

			NavigationLink(value: SettingsDestination.tagBlocklist) {
				Label {
					Text("Tag & Metadata Blacklist", comment: "Tag & Metadata Blacklist")
				} icon: {
					SettingsIconBadge(systemImage: "eye.slash.fill", color: .red)
				}
			}

			Toggle(isOn: $model.showLastUpdatedLabel) {
				Label {
					Text(NSLocalizedString("Show Last Updated Label", comment: "Show Last Updated Label"))
				} icon: {
					SettingsIconBadge(systemImage: "clock.fill", color: .teal)
				}
			}
		} header: {
			Text("Timeline", comment: "Timeline section header")
		}
	}

	private var readingActivitySection: some View {
		Section {
			NavigationLink(value: SettingsDestination.readingTime) {
				Label {
					Text("Reading Time", comment: "Reading Time")
				} icon: {
					SettingsIconBadge(systemImage: "hourglass", color: .cyan)
				}
			}
			NavigationLink(value: SettingsDestination.readingStats) {
				Label {
					Text("Reading Stats", comment: "Reading Stats")
				} icon: {
					SettingsIconBadge(systemImage: "chart.bar.fill", color: .indigo)
				}
			}
			NavigationLink(value: SettingsDestination.activityHistory) {
				Label {
					Text("Activity History", comment: "Activity History")
				} icon: {
					SettingsIconBadge(systemImage: "clock.fill", color: .purple)
				}
			}
			NavigationLink(value: SettingsDestination.allHighlights) {
				Label {
					Text("All Highlights", comment: "All Highlights")
				} icon: {
					SettingsIconBadge(systemImage: "text.quote", color: .yellow)
				}
			}
			NavigationLink(value: SettingsDestination.annotations) {
				Label {
					Text("Highlights & Notes", comment: "Highlights & Notes")
				} icon: {
					SettingsIconBadge(systemImage: "highlighter", color: .orange)
				}
			}
		} header: {
			Text("Reading Activity", comment: "Reading Activity section header")
		}
	}

	private var readerSection: some View {
		Section {
			NavigationLink(value: SettingsDestination.articleTheme) {
				LabeledContent {
					Text(model.currentThemeName)
						.foregroundStyle(.secondary)
				} label: {
					Label {
						Text(NSLocalizedString("Theme", comment: "Theme"))
					} icon: {
						SettingsIconBadge(systemImage: "doc.richtext.fill", color: .purple)
					}
				}
			}

			NavigationLink(value: SettingsDestination.toolbars) {
				Label {
					Text("Toolbars", comment: "Toolbars")
				} icon: {
					SettingsIconBadge(systemImage: "menubar.rectangle", color: .indigo)
				}
			}
			NavigationLink(value: SettingsDestination.fullScreenReading) {
				Label {
					Text("Full Screen Reading", comment: "Full Screen Reading")
				} icon: {
					SettingsIconBadge(systemImage: "arrow.up.left.and.arrow.down.right", color: .green)
				}
			}
			NavigationLink(value: SettingsDestination.textReplacement) {
				Label {
					Text("Text Replacement", comment: "Text Replacement")
				} icon: {
					SettingsIconBadge(systemImage: "textformat.abc", color: .pink)
				}
			}

			Toggle(isOn: $model.openLinksInNectar) {
				Label {
					Text(NSLocalizedString("Open Links in Nectar", comment: "Open Links in Nectar"))
				} icon: {
					SettingsIconBadge(systemImage: "safari.fill", color: .blue)
				}
			}

			Toggle(isOn: $model.disableArticleLinks) {
				Label {
					Text(NSLocalizedString("Disable Links in Works", comment: "Disable Links in Works"))
				} icon: {
					SettingsIconBadge(systemImage: "link.badge.plus", color: .red)
				}
			}

			SettingsDialogRow(
				title: NSLocalizedString("Import AO3 Links in Works", comment: "Setting label for importing AO3 work or series links tapped inside a work"),
				value: model.ao3WorkLinkTapBehavior.localizedTitle,
				systemImage: "square.and.arrow.down.fill",
				badgeColor: .orange
			) {
				actions.isAO3WorkLinkImportDialogPresented = true
			}

			Toggle(isOn: $model.showFeedNameInReaderView) {
				Label {
					Text(NSLocalizedString("Show Shelf Name in Reader View", comment: "Show Shelf Name in Reader View"))
				} icon: {
					SettingsIconBadge(systemImage: "tag.fill", color: .teal)
				}
			}
		} header: {
			Text("Reader", comment: "Reader section header")
		}
	}

	private var appearanceSection: some View {
		Section {
			NavigationLink(value: SettingsDestination.colorPalette) {
				LabeledContent {
					Text(model.colorPaletteDescription)
						.foregroundStyle(.secondary)
				} label: {
					Label {
						Text(NSLocalizedString("Color Palette", comment: "Color Palette"))
					} icon: {
						SettingsIconBadge(systemImage: "paintpalette.fill", color: .pink)
					}
				}
			}
			NavigationLink(value: SettingsDestination.accentColor) {
				LabeledContent {
					Text(model.accentColorDescription)
						.foregroundStyle(.secondary)
				} label: {
					Label {
						Text(NSLocalizedString("Accent Color", comment: "Accent Color"))
					} icon: {
						SettingsIconBadge(systemImage: "drop.halffull", color: .blue)
					}
				}
			}
			NavigationLink(value: SettingsDestination.widgets) {
				Label {
					Text(NSLocalizedString("Widgets", comment: "Widgets"))
				} icon: {
					SettingsIconBadge(systemImage: "square.grid.2x2.fill", color: .teal)
				}
			}
			Toggle(isOn: $model.hapticsEnabled) {
				Label {
					Text(NSLocalizedString("Haptic Feedback", comment: "Haptic Feedback toggle"))
				} icon: {
					SettingsIconBadge(systemImage: "waveform", color: .purple)
				}
			}
		} header: {
			Text("Appearance", comment: "Appearance section header")
		}
	}

	private var troubleshootingSection: some View {
		Section {
			NavigationLink(value: SettingsDestination.errorLog) {
				Label {
					Text("Error Log", comment: "Error Log")
				} icon: {
					SettingsIconBadge(systemImage: "exclamationmark.bubble.fill", color: .red)
				}
			}
			NavigationLink(value: SettingsDestination.activityLog) {
				Label {
					Text("Activity Log", comment: "Activity Log")
				} icon: {
					SettingsIconBadge(systemImage: "clock.arrow.circlepath", color: .orange)
				}
			}
			NavigationLink(value: SettingsDestination.currentActivity) {
				Label {
					Text("Current Activity", comment: "Current Activity")
				} icon: {
					SettingsIconBadge(systemImage: "arrow.triangle.2.circlepath", color: .blue)
				}
			}
			NavigationLink(value: SettingsDestination.accountStats) {
				Label {
					Text("Library Stats & Storage", comment: "Library Stats & Storage")
				} icon: {
					SettingsIconBadge(systemImage: "internaldrive.fill", color: .gray)
				}
			}
			NavigationLink(value: SettingsDestination.libraryCleanup) {
				Label {
					Text("Library Cleanup", comment: "Library Cleanup")
				} icon: {
					SettingsIconBadge(systemImage: "sparkles", color: .blue)
				}
			}
			NavigationLink(value: SettingsDestination.dinosaurs) {
				Label {
					Text("Dinosaurs", comment: "Dinosaurs")
				} icon: {
					SettingsIconBadge(systemImage: "fossil.shell.fill", color: .green)
				}
			}
		} header: {
			Text("Troubleshooting", comment: "Troubleshooting section header")
		}
	}

	private var helpSection: some View {
		Section {
			NavigationLink(value: SettingsDestination.about) {
				Label {
					Text("About Nectar", comment: "About Nectar")
				} icon: {
					SettingsIconBadge(systemImage: "info.circle.fill", color: .gray)
				}
			}
			Button {
				actions.presentGuide()
			} label: {
				Label {
					Text("Guide", comment: "Guide")
						.foregroundStyle(.primary)
				} icon: {
					SettingsIconBadge(systemImage: "book.fill", color: .blue)
				}
			}
		} header: {
			Text("Help", comment: "Help section header")
		}
	}

	private var storageAndBackupSection: some View {
		Section {
			Button {
				actions.exportBackup()
			} label: {
				HStack {
					Label {
						Text("Backup", comment: "Backup")
							.foregroundStyle(.primary)
					} icon: {
						SettingsIconBadge(systemImage: "externaldrive.fill.badge.plus", color: .blue)
					}
					if actions.isExportingBackup {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(actions.isExportingBackup)
			Button {
				actions.restoreBackup()
			} label: {
				Label {
					Text("Restore from Backup…", comment: "Restore from Backup…")
						.foregroundStyle(.primary)
				} icon: {
					SettingsIconBadge(systemImage: "arrow.counterclockwise", color: .green)
				}
			}
			NavigationLink(value: SettingsDestination.automaticBackups) {
				Label {
					Text("Automatic Backups", comment: "Automatic Backups settings link")
				} icon: {
					SettingsIconBadge(systemImage: "clock.arrow.2.circlepath", color: .indigo)
				}
			}
			NavigationLink(value: SettingsDestination.historyPrivacy) {
				Label {
					Text("History & Privacy", comment: "History and Privacy settings link")
				} icon: {
					SettingsIconBadge(systemImage: "clock.fill", color: .teal)
				}
			}
		} header: {
			Text("Storage & Backup", comment: "Storage & Backup section header")
		}
	}

	private var buildFooterSection: some View {
		Section {
		} footer: {
			Text(model.buildVersionText)
				.font(.caption2)
				.foregroundStyle(.secondary)
				.textSelection(.enabled)
		}
	}

	// MARK: - Destinations

	@ViewBuilder
	private func destinationView(for destination: SettingsDestination) -> some View {
		switch destination {
		case .ao3Account:
			AO3AccountSettingsView(
				onShowWorksNeedingAttention: { path.append(.ao3WorksNeedingAttention) }
			)
		case .ao3WorksNeedingAttention:
			AO3WorksNeedingAttentionView(onReviewUpdate: { accountID, articleID in
				actions.openArticleFromSettings(articleID: articleID, accountID: accountID)
			})
		case .tagBlocklist:
			TagBlocklistView(onShowHiddenWorks: {
				actions.showHiddenWorksTimeline()
			})
		case .timelineLayout:
			TimelineCustomizerView()
		case .articleTheme:
			ArticleThemeListView()
		case .toolbars:
			ToolbarsSettingsView()
		case .fullScreenReading:
			FullScreenReadingView()
		case .allHighlights:
			if let primaryAccount = AccountManager.shared.sortedAccounts.first {
				AnnotationsListView(
					account: primaryAccount,
					scope: .everything,
					onDeleteAnnotation: { annotation in
						actions.revertAnnotationDOMIfCurrentlyOpen(annotation)
					},
					onNavigateToAnnotation: { annotation in
						actions.navigateToAnnotationFromSettings(annotation, account: primaryAccount)
					}
				)
			} else {
				EmptyStateView(
					title: Text(verbatim: NSLocalizedString("No Highlights", comment: "Annotations list empty state title")),
					systemImage: "highlighter",
					description: Text("Select text in a work to highlight it.", comment: "Annotations list empty state message")
				)
			}
		case .annotations:
			AnnotationsSettingsView(
				onExportCSV: { _, _ in actions.beginExportAnnotationsCSV() },
				onExportSQLite: { _, _ in actions.beginExportAnnotationsSQLite() },
				onDeleteAnnotation: { annotation in
					actions.revertAnnotationDOMIfCurrentlyOpen(annotation)
				},
				onNavigateToAnnotation: { annotation, account in
					actions.navigateToAnnotationFromSettings(annotation, account: account)
				}
			)
		case .textReplacement:
			TextReplacementSettingsView(
				currentWork: actions.currentWorkForTextReplacementOverride
			)
		case .readingTime:
			ReadingTimeSettingsView()
		case .readingStats:
			ReadingStatsView()
		case .activityHistory:
			ActivityHistoryView(
				onOpenWork: { workID in
					actions.openArticleFromSettings(articleID: workID, accountID: AccountManager.shared.defaultAccount.accountID)
				},
				onOpenAnnotation: { workID, annotationID in
					actions.openAnnotationFromSettings(
						articleID: workID,
						annotationID: annotationID,
						accountID: AccountManager.shared.defaultAccount.accountID
					)
				},
				onRunSearch: { query, filterSummary in
					actions.runSearchFromSettings(query: query, filterSummary: filterSummary)
				}
			)
		case .colorPalette:
			ColorPaletteSettingsView()
		case .accentColor:
			AccentColorSettingsView()
		case .widgets:
			WidgetSettingsView()
		case .errorLog:
			ErrorLogView()
		case .currentActivity:
			CurrentActivityView()
		case .activityLog:
			ActivityLogView()
		case .accountStats:
			AccountStatsView(onOpenOrphanedWorksShelf: {
				actions.openOrphanedWorksShelf()
			})
		case .libraryCleanup:
			LibraryCleanupView(onOpenOrphanedWorksShelf: {
				actions.openOrphanedWorksShelf()
			})
		case .dinosaurs:
			DinosaursView(
				dismissAndPresent: { dinosaur in
					actions.dismissAndDiscloseDinosaur(dinosaur)
				},
				openWork: { articleID, accountID in
					actions.openArticleFromSettings(articleID: articleID, accountID: accountID)
				}
			)
		case .automaticBackups:
			AutomaticBackupSettingsView()
		case .historyPrivacy:
			HistoryPrivacySettingsView(
				onOpenWork: { workID in
					actions.openArticleFromSettings(articleID: workID, accountID: AccountManager.shared.defaultAccount.accountID)
				},
				onOpenAnnotation: { workID, annotationID in
					actions.openAnnotationFromSettings(
						articleID: workID,
						annotationID: annotationID,
						accountID: AccountManager.shared.defaultAccount.accountID
					)
				},
				onRunSearch: { query, filterSummary in
					actions.runSearchFromSettings(query: query, filterSummary: filterSummary)
				}
			)
		case .about:
			AboutView()
		}
	}
}

private struct SettingsDialogRow: View {
	let title: String
	let value: String
	let systemImage: String
	let badgeColor: Color
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			LabeledContent {
				Text(value)
					.foregroundStyle(.secondary)
			} label: {
				Label {
					Text(title)
						.foregroundStyle(.primary)
				} icon: {
					SettingsIconBadge(systemImage: systemImage, color: badgeColor)
				}
			}
		}
	}
}

private struct SettingsIconBadge: View {
	let systemImage: String
	let color: Color

	var body: some View {
		Image(systemName: systemImage)
			.resizable()
			.renderingMode(.template)
			.foregroundStyle(.white)
			.scaledToFit()
			.padding(5.5)
			.frame(width: 29, height: 29)
			.background(color, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
	}
}
