//
//  SettingsView+Sections.swift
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

	// MARK: - Sections

	@ViewBuilder
	var doneButton: some View {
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

	var searchResultsSection: some View {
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
						case .ambrosiaFeedMode:
							actions.isAmbrosiaFeedModeDialogPresented = true
						}
					} label: {
						searchResultLabel(for: item)
					}
				}
			}
		}
	}

	func searchResultLabel(for item: SettingsSearchItem) -> some View {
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

	var ao3Section: some View {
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

	var importExportSection: some View {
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
				title: NSLocalizedString("Ambrosia Feed Mode", comment: "Ambrosia Feed Mode"),
				value: model.ambrosiaFeedModeText,
				systemImage: "arrow.left.arrow.right",
				badgeColor: .purple
			) {
				actions.isAmbrosiaFeedModeDialogPresented = true
			}

			Toggle(isOn: $model.ambrosiaLANAutoPrefetchEnabled) {
				Label {
					Text("Auto-Fetch Book Text on Wi-Fi", comment: "Ambrosia LAN auto-prefetch toggle")
				} icon: {
					SettingsIconBadge(systemImage: "wifi", color: .teal)
				}
			}
		} header: {
			Text("Import & Export", comment: "Import & Export section header")
		}
	}

	var timelineSection: some View {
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

	var readingActivitySection: some View {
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

	var readerSection: some View {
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

	var appearanceSection: some View {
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

	var troubleshootingSection: some View {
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

	var helpSection: some View {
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

	var storageAndBackupSection: some View {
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

	var buildFooterSection: some View {
		Section {
		} footer: {
			Text(model.buildVersionText)
				.font(.caption2)
				.foregroundStyle(.secondary)
				.textSelection(.enabled)
		}
	}

}
