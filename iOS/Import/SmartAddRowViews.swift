//
//  SmartAddRowViews.swift
//  Nectar
//
//  Row and banner subviews for SmartAddSheetView.
//

import SwiftUI
import Account
import AO3Kit
import RSParser

struct SmartAddRateLimitBanner: View {
	let message: String
	let actionTitle: String?
	let onAction: (() -> Void)?

	init(message: String, actionTitle: String? = nil, onAction: (() -> Void)? = nil) {
		self.message = message
		self.actionTitle = actionTitle
		self.onAction = onAction
	}

	var body: some View {
		HStack(alignment: .center, spacing: 10) {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(.orange)
				.accessibilityHidden(true)
			Text(message)
				.font(.footnote)
				.foregroundStyle(.primary)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 4)
			if let actionTitle, let onAction {
				Button(actionTitle, action: onAction)
					.font(.footnote.weight(.semibold))
					.buttonStyle(.bordered)
					.tint(.orange)
			}
		}
		.padding(.vertical, 4)
	}
}

struct SelectableCheckmarkRow<Content: View>: View {
	let isSelected: Bool
	let onToggle: () -> Void
	@ViewBuilder let content: () -> Content

	@ScaledMetric(relativeTo: .body) private var checkmarkSize: CGFloat = 22

	var body: some View {
		HStack(alignment: .top, spacing: 12) {
			Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
				.font(.system(size: checkmarkSize))
				.foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
				.padding(.top, 1)
				.accessibilityHidden(true)

			content()
				.frame(maxWidth: .infinity, alignment: .leading)
				.opacity(isSelected ? 1.0 : 0.48)
		}
		.contentShape(Rectangle())
		.onTapGesture(perform: onToggle)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
		.accessibilityAction {
			onToggle()
		}
	}
}

struct SmartAddOneTimeRow: View {
	let item: LinkTriageParser.OneTimeItem
	let isSelected: Bool
	var isRecentlyAdded: Bool = false
	let resolvedState: SmartAddViewModel.ResolvedItemState?
	let onToggle: () -> Void
	let onRequestSignIn: () -> Void

	var body: some View {
		SelectableCheckmarkRow(isSelected: isSelected, onToggle: onToggle) {
			VStack(alignment: .leading, spacing: 4) {
				switch resolvedState {
				case nil:
					unresolvedContent
				case .work(let metadata):
					resolvedWorkContent(metadata)
				case .series(let overview):
					resolvedSeriesContent(overview)
				case .requiresSignIn:
					requiresSignInContent
				case .failed(let message):
					failedContent(message)
				}
			}
		}
	}

	@ViewBuilder
	private var unresolvedContent: some View {
		HStack(spacing: 6) {
			Text(item.canonicalDisplayString)
				.font(.subheadline)
				.lineLimit(1)
				.truncationMode(.middle)
			if isRecentlyAdded {
				Text("New")
					.font(.caption2.weight(.semibold))
					.padding(.horizontal, 6)
					.padding(.vertical, 1)
					.background(Color.accentColor.opacity(0.14), in: Capsule())
					.foregroundStyle(Color.accentColor)
			}
		}
		if case .series = item.kind {
			Text("AO3 Series")
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}

	@ViewBuilder
	private func resolvedWorkContent(_ metadata: AO3LightweightMetadata) -> some View {
		let displayTitle = (metadata.title?.isEmpty == false) ? metadata.title! : item.canonicalDisplayString
		Text(displayTitle)
			.font(.subheadline.weight(.semibold))
			.fixedSize(horizontal: false, vertical: true)

		let metaLine = workMetaLine(for: metadata)
		if !metaLine.isEmpty {
			Text(metaLine)
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}

		let chips = workTagChips(for: metadata)
		TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
			SmartAddChip(text: "1st ch. stub", tint: .green)
			ForEach(chips, id: \.self) { chip in
				SmartAddChip(text: chip, tint: .secondary)
			}
		}
		.padding(.top, 2)

		Text(item.canonicalDisplayString)
			.font(.caption2)
			.foregroundStyle(.secondary)
			.lineLimit(1)
			.truncationMode(.middle)
	}

	@ViewBuilder
	private func resolvedSeriesContent(_ overview: AO3SeriesListingExtractor.SeriesOverview) -> some View {
		let fallbackTitle: String = {
			if case .series(let seriesID) = item.kind {
				return "AO3 Series \(seriesID)"
			}
			return item.canonicalDisplayString
		}()
		let displayTitle = (overview.title?.isEmpty == false) ? overview.title! : fallbackTitle
		Text(displayTitle)
			.font(.subheadline.weight(.semibold))
			.fixedSize(horizontal: false, vertical: true)

		Text(seriesMetaLine(for: overview))
			.font(.caption)
			.foregroundStyle(.secondary)

		TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
			SmartAddChip(text: "Series overview", tint: .green)
		}
		.padding(.top, 2)

		Text(item.canonicalDisplayString)
			.font(.caption2)
			.foregroundStyle(.secondary)
			.lineLimit(1)
			.truncationMode(.middle)
	}

	@ViewBuilder
	private var requiresSignInContent: some View {
		Text(item.canonicalDisplayString)
			.font(.subheadline)
			.lineLimit(1)
			.truncationMode(.middle)
		Button(action: onRequestSignIn) {
			Label("Requires AO3 sign-in", systemImage: "exclamationmark.circle")
				.font(.caption.weight(.medium))
				.foregroundStyle(.red)
		}
		.buttonStyle(.plain)
	}

	@ViewBuilder
	private func failedContent(_ message: String) -> some View {
		Text(item.canonicalDisplayString)
			.font(.subheadline)
			.lineLimit(1)
			.truncationMode(.middle)
		Text(message)
			.font(.caption)
			.foregroundStyle(.red)
			.fixedSize(horizontal: false, vertical: true)
	}

	private func workMetaLine(for metadata: AO3LightweightMetadata) -> String {
		var parts: [String] = []
		let authorNames = metadata.authors.compactMap(\.name).filter { !$0.isEmpty }.sorted()
		if !authorNames.isEmpty {
			parts.append("by \(authorNames.joined(separator: ", "))")
		}
		if let firstFandom = metadata.fandoms.first, !firstFandom.isEmpty {
			parts.append(firstFandom)
		}
		if let words = metadata.wordCount {
			parts.append("\(words.formatted()) words")
		}
		if let current = metadata.chapterCurrent {
			let total = metadata.chapterTotal.map(String.init) ?? "?"
			parts.append("\(current)/\(total) chapters")
		}
		return parts.joined(separator: " · ")
	}

	private func workTagChips(for metadata: AO3LightweightMetadata) -> [String] {
		var chips: [String] = []
		if let rating = metadata.ratings.first, !rating.isEmpty {
			chips.append(rating)
		}
		if let relationship = metadata.relationships.first, !relationship.isEmpty {
			chips.append(relationship)
		}
		for tag in metadata.additionalTags where !tag.isEmpty && !chips.contains(tag) {
			if chips.count >= 4 {
				break
			}
			chips.append(tag)
		}
		return Array(chips.prefix(4))
	}

	private func seriesMetaLine(for overview: AO3SeriesListingExtractor.SeriesOverview) -> String {
		let workWord = overview.firstPageWorkCount == 1 ? "work" : "works"
		var line = "\(overview.firstPageWorkCount) \(workWord) on page 1"
		if let totalPages = overview.totalPages {
			let pageWord = totalPages == 1 ? "page" : "pages"
			line += " of \(totalPages) \(pageWord)"
		}
		return line
	}
}

struct SmartAddLiveShelfRow: View {
	let candidate: LinkTriageParser.LiveShelfCandidate
	let isSelected: Bool
	let title: Binding<String>
	let isAO3SignedIn: Bool
	let onToggle: () -> Void
	let onRequestSignIn: () -> Void

	var body: some View {
		if candidate.exceedsLongURLLimit {
			SmartAddOverLimitRow(title: candidate.suggestedTitle, url: candidate.url)
		} else {
			SelectableCheckmarkRow(isSelected: isSelected, onToggle: onToggle) {
				VStack(alignment: .leading, spacing: 4) {
					TextField("Shelf Title", text: title)
						.font(.subheadline.weight(.medium))
					Text(candidate.url.absoluteString)
						.font(.caption2)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
					if candidate.wasNormalizedFromBareProfileOrCollection {
						Text("Normalized to \(candidate.url.path)")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					if candidate.isAutodiscoveryCandidate {
						Text("Will look for an RSS or Atom feed on this site")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					if candidate.requiresAO3SignIn && !isAO3SignedIn {
						Button(action: onRequestSignIn) {
							Label("Requires AO3 sign-in", systemImage: "exclamationmark.circle")
								.font(.caption.weight(.medium))
								.foregroundStyle(.red)
						}
						.buttonStyle(.plain)
					}
				}
			}
		}
	}
}

struct SmartAddIgnoredLinkRow: View {
	let link: LinkTriageParser.IgnoredLink
	let isSelected: Bool
	let onToggle: () -> Void

	var body: some View {
		if link.exceedsLongURLLimit {
			SmartAddOverLimitRow(title: nil, url: link.url)
		} else {
			SelectableCheckmarkRow(isSelected: isSelected, onToggle: onToggle) {
				VStack(alignment: .leading, spacing: 4) {
					Text(link.url.absoluteString)
						.font(.caption)
						.lineLimit(2)
						.truncationMode(.middle)
					Text("Will look for an RSS or Atom feed on this site")
						.font(.caption2)
						.foregroundStyle(.secondary)
				}
			}
		}
	}
}

struct SmartAddOverLimitRow: View {
	let title: String?
	let url: URL

	@ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 22

	var body: some View {
		HStack(alignment: .top, spacing: 12) {
			Image(systemName: "exclamationmark.circle")
				.font(.system(size: iconSize))
				.foregroundStyle(.red)
				.padding(.top, 1)
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 4) {
				if let title, !title.isEmpty {
					Text(title)
						.font(.subheadline.weight(.medium))
						.foregroundStyle(.secondary)
				}
				Text(url.absoluteString)
					.font(.caption2)
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.middle)
				Text("URL too long (\(url.absoluteString.utf8.count.formatted()) characters). AO3 drops the filters on listing URLs over 4,096 characters and shows unfiltered recent works. Remove some filters and try again.")
					.font(.caption)
					.foregroundStyle(.red)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isStaticText)
	}
}

struct SmartAddChip: View {
	let text: String
	let tint: Color

	var body: some View {
		Text(text)
			.font(.caption2.weight(.medium))
			.lineLimit(1)
			.padding(.horizontal, 7)
			.padding(.vertical, 3)
			.foregroundStyle(tint)
			.background(
				Capsule()
					.fill(tint.opacity(0.14))
			)
	}
}
