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

	@Published var isAmbrosiaFeedModeDialogPresented = false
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
				let zipURL = try await DatabaseMaintenanceCoordinator.shared.withMaintenance(kind: .backupExport, detail: "Manual Backup") {
					await GuideSampleWork.cleanupAllAccounts()
					return try await ActivityLog.shared.logActivity(owner: .app, kind: .exportBackup) {
						try await BackupManager.exportBackup(includeSettings: includeSettings)
					}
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
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		coordinator.dismissModalAndNavigate(
			from: host,
			style: .dismissThenAct,
			afterDismiss: {
				GuideTourCoordinator.shared.start(from: rootSplit)
			}
		)
	}

	func dismissAndDiscloseDinosaur(_ dinosaur: DinosaurRow) {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		coordinator.openFeedFromModal(dinosaur.feed, dismissing: host)
	}

	func openOrphanedWorksShelf() {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		coordinator.dismissModalAndNavigate(
			from: host,
			style: .revealDestinationUnderModal,
			applyUnderModal: {
				coordinator.openOrphanedWorksShelf(columnPolicy: .withoutAnimation)
			}
		)
	}

	func openArticleFromSettings(articleID: String, accountID: String) {
		openArticleFromSettings(articleID: articleID, accountID: accountID, openWorkHistory: false)
	}

	func openWorkHistoryFromSettings(articleID: String, accountID: String) {
		openArticleFromSettings(articleID: articleID, accountID: accountID, openWorkHistory: true)
	}

	private func openArticleFromSettings(articleID: String, accountID: String, openWorkHistory: Bool) {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		let preferredAccount = AccountManager.shared.existingAccount(accountID: accountID)
		coordinator.dismissModalAndNavigate(
			from: host,
			style: .revealDestinationUnderModal,
			prepare: { () async -> Article? in
				var resolvedAccount: Account?
				if let preferredAccount,
				   await coordinator.selectArticleDirectly(articleID, account: preferredAccount, columnPolicy: .withoutAnimation) {
					resolvedAccount = preferredAccount
				} else {
					for account in AccountManager.shared.activeAccounts where account.accountID != preferredAccount?.accountID {
						if await coordinator.selectArticleDirectly(articleID, account: account, columnPolicy: .withoutAnimation) {
							resolvedAccount = account
							break
						}
					}
				}
				guard openWorkHistory, let resolvedAccount else {
					return nil
				}
				return await resolvedAccount.fetchArticlesAsync(.articleIDs([articleID])).first
			},
			afterDismiss: { workHistoryArticle in
				if let workHistoryArticle {
					coordinator.presentWorkInfo(for: workHistoryArticle, from: rootSplit, openHistory: true)
				}
			}
		)
	}

	func openAnnotationFromSettings(articleID: String, annotationID: String, accountID: String) {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		let preferredAccount = AccountManager.shared.existingAccount(accountID: accountID)
		coordinator.dismissModalAndNavigate(
			from: host,
			style: .revealDestinationUnderModal,
			prepare: {
				if let preferredAccount,
				   await coordinator.openArticleAndNavigateToAnnotation(
					articleID: articleID,
					annotationID: annotationID,
					account: preferredAccount,
					columnPolicy: .withoutAnimation
				   ) {
					return
				}
				for account in AccountManager.shared.activeAccounts where account.accountID != preferredAccount?.accountID {
					if await coordinator.openArticleAndNavigateToAnnotation(
						articleID: articleID,
						annotationID: annotationID,
						account: account,
						columnPolicy: .withoutAnimation
					) {
						return
					}
				}
			}
		)
	}

	func runSearchFromSettings(query: String, filterSummary: String?) {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		let scope = ActivityHistoryRowAction.searchScope(for: filterSummary)
		coordinator.dismissModalAndNavigate(
			from: host,
			style: .revealDestinationUnderModal,
			applyUnderModal: {
				coordinator.selectArticle(nil, columnPolicy: .deferred)
				coordinator.showColumn(.supplementary, policy: .withoutAnimation)
			},
			afterDismiss: {
				coordinator.showSearch(query: query, scope: scope, columnPolicy: .withoutAnimation)
			}
		)
	}

	func showHiddenWorksTimeline() {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		coordinator.dismissModalAndNavigate(
			from: host,
			style: .revealDestinationUnderModal,
			applyUnderModal: {
				coordinator.showHiddenWorksTimeline(columnPolicy: .withoutAnimation)
			}
		)
	}

	func navigateToAnnotationFromSettings(_ annotation: Annotation, account: Account) {
		guard let host = hostingController,
		      let rootSplit = presentingParentController as? RootSplitViewController,
		      let coordinator = rootSplit.coordinator else {
			return
		}
		let alreadyOpen = coordinator.currentArticleViewController?.article?.articleID == annotation.articleID
		coordinator.dismissModalAndNavigate(
			from: host,
			style: SceneCoordinator.resolvedModalNavigationStyle(changesUnderlyingScreen: !alreadyOpen),
			prepare: { () async -> Bool in
				if alreadyOpen {
					return true
				}
				return await coordinator.selectArticleDirectly(
					annotation.articleID,
					account: account,
					columnPolicy: .withoutAnimation
				)
			},
			afterDismiss: { didSelect in
				guard didSelect else { return }
				coordinator.currentArticleViewController?.navigateToAnnotation(
					annotation,
					account: account,
					popAfterNavigating: false,
					waitForPageLoad: !alreadyOpen
				)
			}
		)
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
			let articles = await account.fetchArticlesAsync(articleIDs: articleIDs, includeContent: false)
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
	@State var path: [SettingsDestination] = []
	@State private var didScrollToArticles = false
	@State var searchText = ""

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
				NSLocalizedString("Ambrosia Feed Mode", comment: "Ambrosia feed mode picker title"),
				isPresented: $actions.isAmbrosiaFeedModeDialogPresented,
				titleVisibility: .visible
			) {
				Button(NSLocalizedString("Summary (On-Demand)", comment: "Ambrosia feed mode")) {
					model.ambrosiaFeedMode = .summary
				}
				Button(NSLocalizedString("Full Text", comment: "Ambrosia feed mode")) {
					model.ambrosiaFeedMode = .full
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
			} message: {
				Text("Summary mode syncs catalog metadata quickly and fetches full book text from Ambrosia on demand or over Wi-Fi.", comment: "Ambrosia feed mode picker explanation")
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

}
