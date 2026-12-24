//
//  SettingsView+Destinations.swift
//  Nectar
//

import SwiftUI
import UIKit
import Account
import ActivityLog
import Articles
import BackupRestore
import ErrorLog

extension SettingsView {

	// MARK: - Destinations

	@ViewBuilder
	func destinationView(for destination: SettingsDestination) -> some View {
		switch destination {
		case .ao3Account:
			AO3AccountSettingsView(
				onShowWorksNeedingAttention: { path.append(.ao3WorksNeedingAttention) }
			)
		case .ao3WorksNeedingAttention:
			AO3WorksNeedingAttentionView(onReviewUpdate: { accountID, articleID in
				actions.openWorkHistoryFromSettings(articleID: articleID, accountID: accountID)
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

struct SettingsDialogRow: View {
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

struct SettingsIconBadge: View {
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
