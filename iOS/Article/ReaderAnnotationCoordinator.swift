//
//  ReaderAnnotationCoordinator.swift
//  NetNewsWire-iOS
//
//  Owns highlight/note/text-edit annotation state, JS bridge orchestration,
//  ephemeral render-time text replacements, and persistence for WebViewController.
//

import UIKit
import SwiftUI
import WebKit
import Articles
import Account
import AnnotationsKit
import ErrorLog
import AO3Kit
import ArticleTheming
import HexColor
import os

// MARK: - Annotation Bridge Types

/// Shapes returned by annotations.js (renderAnnotationsEncoded/addHighlightFromSelection)
/// over the base64-JSON bridge: `AnnotationSelector` is a live selection resolved to a
/// selector; `ReanchorReport` is a render's {moved, orphanedIDs} report.
struct AnnotationSelector: Codable {
	let annotationID: String
	let color: String
	let quoteExact: String
	let quotePrefix: String
	let quoteSuffix: String
	let rootSelector: String
	let startOffset: Int
	let endOffset: Int
	let chapterTitle: String?
}

struct ReanchorReport: Codable {
	struct Moved: Codable {
		let annotationID: String
		let startOffset: Int
		let endOffset: Int
		let quoteExact: String
		let quotePrefix: String
		let quoteSuffix: String
		let chapterTitle: String?
	}
	let moved: [Moved]
	let orphanedIDs: [String]
}

/// Shape returned by annotations.js's computeTextEditPlanEncoded: an overlap
/// conflict, or the other rows an edit's length delta shifts.
struct TextEditPlan: Codable {
	struct Shifted: Codable {
		let annotationID: String
		let startOffset: Int
		let endOffset: Int
		let quoteExact: String
		let quotePrefix: String
		let quoteSuffix: String
		let chapterTitle: String?
	}
	let status: String
	let delta: Int?
	let shifted: [Shifted]
	let conflictingAnnotationID: String?

	private enum CodingKeys: String, CodingKey {
		case status, delta, shifted, conflictingAnnotationID
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		status = try container.decode(String.self, forKey: .status)
		delta = try container.decodeIfPresent(Int.self, forKey: .delta)
		shifted = try container.decodeIfPresent([Shifted].self, forKey: .shifted) ?? []
		conflictingAnnotationID = try container.decodeIfPresent(String.self, forKey: .conflictingAnnotationID)
	}
}

// MARK: - Presentation Delegate

@MainActor
protocol ReaderAnnotationPresentationDelegate: AnyObject {
	func convertWebViewRect(_ rect: CGRect) -> CGRect?
	func presentHighlightColorPopover(sourceRect: CGRect, onSelectColor: @escaping (Annotation.Color) -> Void)
	func presentNoteEditor(
		for annotation: Annotation,
		onSave: @escaping (String?, Annotation.Color, String?, Bool) -> Void,
		onDelete: @escaping () -> Void
	)
	func presentTextEditOverlapAlert()
}

// MARK: - ReaderAnnotationCoordinator

@MainActor
final class ReaderAnnotationCoordinator {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ReaderAnnotationCoordinator")

	private let jsBridge: ReaderJSBridge
	private let currentArticle: () -> Article?
	private let currentGeneration: () -> Int
	private let currentWindowScrollY: () -> Int
	private let pushJumpOrigin: (Double) -> Void
	private let onTextReplacementReplacementsApplied: () -> ((Int) -> Void)?
	private let annotationCreationMethodProvider: () -> AnnotationCreationMethod
	private let defaultAnnotationColorProvider: () -> Annotation.Color

	weak var presentationDelegate: ReaderAnnotationPresentationDelegate?

	/// Selection rect in host view coordinates while a non-empty highlightable
	/// selection exists in `.nativeMenu` mode.
	private(set) var currentSelectionRect: CGRect?

	var isSelectionHighlightable: Bool {
		currentSelectionRect != nil
	}

	init(
		jsBridge: ReaderJSBridge,
		currentArticle: @escaping () -> Article?,
		currentGeneration: @escaping () -> Int,
		currentWindowScrollY: @escaping () -> Int,
		pushJumpOrigin: @escaping (Double) -> Void,
		onTextReplacementReplacementsApplied: @escaping () -> ((Int) -> Void)? = { nil },
		annotationCreationMethodProvider: @escaping () -> AnnotationCreationMethod = { AppDefaults.shared.annotationCreationMethod },
		defaultAnnotationColorProvider: @escaping () -> Annotation.Color = { AppDefaults.shared.defaultAnnotationColor }
	) {
		self.jsBridge = jsBridge
		self.currentArticle = currentArticle
		self.currentGeneration = currentGeneration
		self.currentWindowScrollY = currentWindowScrollY
		self.pushJumpOrigin = pushJumpOrigin
		self.onTextReplacementReplacementsApplied = onTextReplacementReplacementsApplied
		self.annotationCreationMethodProvider = annotationCreationMethodProvider
		self.defaultAnnotationColorProvider = defaultAnnotationColorProvider
	}

	func resetSelectionState() {
		currentSelectionRect = nil
	}

	static func decodeAnnotationSelector(base64: String) -> AnnotationSelector? {
		guard let data = Data(base64Encoded: base64) else { return nil }
		return try? JSONDecoder().decode(AnnotationSelector.self, from: data)
	}

	static func decodeReanchorReport(base64: String) -> ReanchorReport? {
		guard let data = Data(base64Encoded: base64) else { return nil }
		return try? JSONDecoder().decode(ReanchorReport.self, from: data)
	}

	nonisolated static func textEditBaseParameters(for annotation: Annotation) -> (originalText: String, liveEndOffset: Int) {
		let originalText = annotation.originalText ?? annotation.quoteExact
		let currentRenderedText = annotation.replacementText ?? annotation.quoteExact
		let liveEndOffset = annotation.startOffset + currentRenderedText.utf16.count
		return (originalText: originalText, liveEndOffset: liveEndOffset)
	}

	func initAnnotations() {
		let mode = annotationCreationMethodProvider()
		guard let argsJSON = try? JSONSerialization.data(withJSONObject: ["mode": mode.rawValue]) else { return }
		let encodedArgs = argsJSON.base64EncodedString()

		jsBridge.evaluate("Annotations.initAnnotations(\"\(encodedArgs)\")") { _, error in
			if let error {
				Self.logger.error("initAnnotations: Annotations.initAnnotations() JS call failed: \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	func applyHighlightPaletteColors() {
		let palette = AppDefaults.shared.highlightPalette
		let light = palette.lightHexSet
		let dark = palette.darkHexSet

		let lightBg = ArticleResolvedColors.current(isDark: false)
			.background
			.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
			.cssHexString
		let darkBg = ArticleResolvedColors.current(isDark: true)
			.background
			.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
			.cssHexString

		var declarations = ""
		for color in Annotation.Color.allCases {
			declarations += "document.documentElement.style.setProperty('--nnw-highlight-\(color.rawValue)', '\(light[color])');"
			declarations += "document.documentElement.style.setProperty('--nnw-highlight-\(color.rawValue)-dark', '\(dark[color])');"
		}
		declarations += "document.documentElement.style.setProperty('--nnw-article-bg', '\(lightBg)');"
		declarations += "document.documentElement.style.setProperty('--nnw-article-bg-dark', '\(darkBg)');"

		jsBridge.evaluate(declarations) { _, error in
			if let error {
				Self.logger.error("applyHighlightPaletteColors: JS injection failed: \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	func applyTextReplacementRulesIfNeeded() async {
		guard AppDefaults.shared.textReplacementApplyAutomatically else { return }
		guard let article = currentArticle() else { return }
		guard !AppDefaults.shared.isTextReplacementDisabled(forBookKey: article.bookKey) else { return }
		let articleID = article.articleID
		let generation = currentGeneration()

		var table = TextReplacementRuleTable()
		if AppDefaults.shared.textReplacementTypoFixesEnabled {
			table.rules.append(contentsOf: AppDefaults.shared.textReplacementTypoTable.rules)
		}
		let mergedReaderInsertTable = AppDefaults.shared.textReplacementPerWorkOverride.mergedReaderInsertTable(
			forBookKey: article.bookKey,
			global: AppDefaults.shared.textReplacementReaderInsertTable
		)
		table.rules.append(contentsOf: mergedReaderInsertTable.rules)
		table.rules.append(contentsOf: AppDefaults.shared.textReplacementCustomTable.rules)
		let quoteConversionEnabled = AppDefaults.shared.textReplacementQuoteConversionEnabled
		guard !table.rules.isEmpty || quoteConversionEnabled else { return }

		guard let textResult = try? await jsBridge.evaluateAsync("Annotations.getArticleText(\".articleBody\")"),
			  let text = textResult as? String, !text.isEmpty else {
			return
		}
		guard isCurrentArticleStillLoaded(articleID: articleID, generation: generation) else { return }

		let finalTable = table
		let descending = await Task.detached(priority: .userInitiated) {
			var matches = TextReplacementRuleEngine.findMatches(applying: finalTable, to: text)
			if quoteConversionEnabled {
				let ruleRanges = matches.map { NSRange(location: $0.startOffset, length: $0.endOffset - $0.startOffset) }
				let quoteMatches = TextReplacementQuoteConversion.findMatches(in: text).filter { quoteMatch in
					let quoteRange = NSRange(location: quoteMatch.startOffset, length: quoteMatch.endOffset - quoteMatch.startOffset)
					return !ruleRanges.contains { NSIntersectionRange($0, quoteRange).length > 0 }
				}
				matches.append(contentsOf: quoteMatches)
			}
			return matches.sorted { $0.startOffset > $1.startOffset }
		}.value

		guard !descending.isEmpty, isCurrentArticleStillLoaded(articleID: articleID, generation: generation) else { return }

		let payload = descending.map { [
			"startOffset": $0.startOffset,
			"endOffset": $0.endOffset,
			"replacementText": $0.replacementText
		] as [String: Any] }
		guard let payloadData = try? JSONSerialization.data(withJSONObject: payload) else { return }
		let encoded = payloadData.base64EncodedString()
		let appliedCount = (try? await jsBridge.evaluateAsync("Annotations.applyEphemeralReplacementsEncoded(\"\(encoded)\")") as? Int) ?? 0

		if appliedCount > 0, isCurrentArticleStillLoaded(articleID: articleID, generation: generation) {
			Self.logger.debug("applyTextReplacementRulesIfNeeded: applied \(appliedCount, privacy: .public) render-time replacements for articleID=\(articleID, privacy: .public)")
			onTextReplacementReplacementsApplied()?(appliedCount)
		}
	}

	func setTextReplacementDisabledForCurrentWork(_ disabled: Bool) async {
		if disabled {
			_ = try? await jsBridge.evaluateAsync("Annotations.revertEphemeralReplacements()")
		} else {
			await applyTextReplacementRulesIfNeeded()
		}
	}

	func loadAndRenderAnnotations() async {
		guard let article = currentArticle(), let account = article.account else { return }
		let articleID = article.articleID
		let generation = currentGeneration()

		let annotations = await account.annotations.fetchAnnotations(forArticleID: articleID)
		guard !annotations.isEmpty else { return }

		guard isCurrentArticleStillLoaded(articleID: articleID, generation: generation) else {
			Self.logger.debug("loadAndRenderAnnotations: article or generation changed before annotation fetch resolved, discarding for articleID=\(articleID, privacy: .public)")
			return
		}

		guard let json = try? JSONEncoder().encode(annotations) else { return }
		let encoded = json.base64EncodedString()

		do {
			let result = try await jsBridge.evaluateAsync("Annotations.renderAnnotationsEncoded(\"\(encoded)\")")
			guard isCurrentArticleStillLoaded(articleID: articleID, generation: generation) else {
				Self.logger.debug("loadAndRenderAnnotations: article or generation changed during renderAnnotationsEncoded(), skipping reconcile for articleID=\(articleID, privacy: .public)")
				return
			}
			guard let b64 = result as? String, let report = Self.decodeReanchorReport(base64: b64) else {
				Self.logger.error("loadAndRenderAnnotations: failed to decode ReanchorReport from renderAnnotationsEncoded() result")
				return
			}
			reconcile(report, account: account)
		} catch {
			Self.logger.error("loadAndRenderAnnotations: renderAnnotationsEncoded() JS call failed: \(error.localizedDescription, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Annotations", sourceID: .annotations, operation: "Rendering highlights", error: error)
		}
	}

	private func reconcile(_ report: ReanchorReport, account: Account) {
		guard !report.moved.isEmpty || !report.orphanedIDs.isEmpty else { return }
		let updates = report.moved.map { moved in
			AnnotationReanchorUpdate(
				annotationID: moved.annotationID,
				startOffset: moved.startOffset,
				endOffset: moved.endOffset,
				quoteExact: moved.quoteExact,
				quotePrefix: moved.quotePrefix,
				quoteSuffix: moved.quoteSuffix,
				chapterTitle: moved.chapterTitle
			)
		}
		Task {
			await account.annotations.reanchorAnnotations(updates, orphanedIDs: report.orphanedIDs, orphanedAt: Date())
		}
	}

	func scrollToAnnotation(annotationID: String) {
		pushJumpOrigin(Double(currentWindowScrollY()))
		jsBridge.scrollToAnnotation(annotationID: annotationID)
	}

	func textWasSelected(body: [String: Any]?) {
		guard let body else { return }

		if body["cleared"] as? Bool == true {
			currentSelectionRect = nil
			return
		}

		guard let x = body["x"] as? Double,
			  let y = body["y"] as? Double,
			  let width = body["width"] as? Double,
			  let height = body["height"] as? Double else {
			return
		}

		let rawRect = CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
		guard let convertedRect = presentationDelegate?.convertWebViewRect(rawRect) else {
			return
		}

		switch annotationCreationMethodProvider() {
		case .popup:
			presentationDelegate?.presentHighlightColorPopover(sourceRect: convertedRect) { [weak self] color in
				self?.saveHighlightFromSelection(color: color)
			}
		case .nativeMenu:
			currentSelectionRect = convertedRect
		case .off:
			break
		}
	}

	func nativeMenuHighlightWasTapped() {
		saveHighlightFromSelection(color: defaultAnnotationColorProvider())
	}

	func saveHighlightFromSelection(color: Annotation.Color) {
		guard let article = currentArticle(), let account = article.account else { return }

		let expectedArticleID = article.articleID
		let expectedGeneration = currentGeneration()
		let annotationID = UUID().uuidString
		let args: [String: String] = ["annotationID": annotationID, "color": color.rawValue]
		guard let argsJSON = try? JSONSerialization.data(withJSONObject: args) else { return }
		let encodedArgs = argsJSON.base64EncodedString()

		jsBridge.evaluate("Annotations.addHighlightFromSelection(\"\(encodedArgs)\")") { [weak self] result, error in
			guard let self,
			      self.isCurrentArticleStillLoaded(articleID: expectedArticleID, generation: expectedGeneration) else {
				return
			}
			if let error {
				Self.logger.error("saveHighlightFromSelection: addHighlightFromSelection() JS call failed: \(error.localizedDescription, privacy: .public)")
				return
			}
			guard let b64 = result as? String else {
				Self.logger.error("saveHighlightFromSelection: addHighlightFromSelection() returned an unexpected result type")
				return
			}
			guard let selector = Self.decodeAnnotationSelector(base64: b64) else {
				return
			}

			Haptics.impact(.light)
			let now = Date()
			let annotation = Annotation(
				annotationID: selector.annotationID,
				articleID: article.articleID,
				bookKey: nil,
				quoteExact: selector.quoteExact,
				quotePrefix: selector.quotePrefix,
				quoteSuffix: selector.quoteSuffix,
				rootSelector: selector.rootSelector,
				startOffset: selector.startOffset,
				endOffset: selector.endOffset,
				color: color,
				note: nil,
				chapterTitle: selector.chapterTitle,
				createdAt: now,
				updatedAt: now
			)

			let workTitle = article.title
			let bookKey = article.bookKey.isEmpty ? nil : article.bookKey
			Task {
				await account.annotations.saveAnnotation(annotation)
				ActivityHistoryRecorder.recordAnnotation(
					annotationID: annotation.annotationID,
					workID: annotation.articleID,
					bookKey: bookKey,
					action: "created",
					excerpt: String(annotation.quoteExact.prefix(120)),
					hasNote: annotation.note != nil,
					title: workTitle
				)
			}
		}
	}

	func annotationWasTapped(body: [String: Any]?) {
		guard let article = currentArticle(), let account = article.account,
			  let body, let annotationID = body["annotationID"] as? String else {
			return
		}

		let expectedArticleID = article.articleID
		let expectedGeneration = currentGeneration()
		Task { [weak self] in
			let annotations = await account.annotations.fetchAnnotations(forArticleID: expectedArticleID)
			guard let self,
			      self.isCurrentArticleStillLoaded(articleID: expectedArticleID, generation: expectedGeneration),
			      let annotation = annotations.first(where: { $0.annotationID == annotationID }) else {
				return
			}
			self.openNoteEditor(for: annotation, account: account)
		}
	}

	private func openNoteEditor(for annotation: Annotation, account: Account) {
		presentationDelegate?.presentNoteEditor(
			for: annotation,
			onSave: { [weak self] note, color, editedText, keepHighlight in
				Task { @MainActor [weak self] in
					guard let self else { return }
					await self.saveNoteEdit(annotation: annotation, note: note, color: color, account: account)
					if let editedText {
						await self.saveTextEdit(annotation: annotation, replacementText: editedText, keepHighlight: keepHighlight, account: account)
					} else if keepHighlight != annotation.hasHighlight, annotation.originalText != nil {
						await self.saveHasHighlightChange(annotation: annotation, hasHighlight: keepHighlight, account: account)
					}
				}
			},
			onDelete: { [weak self] in
				self?.deleteAnnotation(annotation, account: account)
			}
		)
	}

	private func isCurrentArticleStillLoaded(articleID: String, generation: Int) -> Bool {
		jsBridge.isCurrent(articleID: articleID, generation: generation)
	}

	func saveNoteEdit(annotation: Annotation, note: String?, color: Annotation.Color, account: Account) async {
		let targetArticleID = annotation.articleID
		let targetGeneration = currentGeneration()
		let sourceArticle = currentArticle()
		let sourceBookKey: String? = {
			if let sourceArticle, sourceArticle.articleID == targetArticleID, !sourceArticle.bookKey.isEmpty {
				return sourceArticle.bookKey
			}
			return annotation.bookKey
		}()
		let sourceTitle: String? = (sourceArticle?.articleID == targetArticleID) ? sourceArticle?.title : nil
		let colorChanged = color != annotation.color
		let noteChanged = note != annotation.note

		if colorChanged, jsBridge.isCurrent(articleID: targetArticleID, generation: targetGeneration) {
			do {
				try await jsBridge.updateAnnotationColor(
					annotationID: annotation.annotationID,
					colorRawValue: color.rawValue,
					articleID: targetArticleID,
					generation: targetGeneration
				)
			} catch {
				Self.logger.error("saveNoteEdit: Annotations.updateAnnotationColor() JS call failed: \(error.localizedDescription, privacy: .public)")
				ErrorLogNotification.post(sourceName: "Annotations", sourceID: .annotations, operation: "Updating highlight color", error: error)
			}
		}

		if colorChanged {
			await account.annotations.updateAnnotationColor(annotationID: annotation.annotationID, color: color)
		}
		if noteChanged {
			await account.annotations.updateAnnotationNote(annotationID: annotation.annotationID, note: note)
		}
		if colorChanged || noteChanged {
			ActivityHistoryRecorder.recordAnnotation(
				annotationID: annotation.annotationID,
				workID: annotation.articleID,
				bookKey: sourceBookKey,
				action: "updated",
				excerpt: String(annotation.quoteExact.prefix(120)),
				hasNote: note != nil,
				title: sourceTitle
			)
		}
	}

	private func saveTextEdit(annotation: Annotation, replacementText: String, keepHighlight: Bool, account: Account) async {
		guard let article = currentArticle() else { return }
		let articleID = article.articleID
		let targetGeneration = currentGeneration()
		let base = Self.textEditBaseParameters(for: annotation)
		let originalText = base.originalText
		let liveEndOffset = base.liveEndOffset
		let replacementLength = replacementText.utf16.count

		let allAnnotations = await account.annotations.fetchAnnotations(forArticleID: articleID)
		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }
		let others = allAnnotations.filter { $0.annotationID != annotation.annotationID }

		let otherPayload = others.map { [
			"annotationID": $0.annotationID,
			"startOffset": $0.startOffset,
			"endOffset": $0.endOffset
		] as [String: Any] }

		let args: [String: Any] = [
			"annotationToEditID": annotation.annotationID,
			"startOffset": annotation.startOffset,
			"endOffset": liveEndOffset,
			"replacementLength": replacementLength,
			"replacementText": replacementText,
			"otherAnnotations": otherPayload,
			"rootSelector": annotation.rootSelector
		]
		guard let argsJSON = try? JSONSerialization.data(withJSONObject: args) else {
			Self.logger.error("saveTextEdit: failed to serialize computeTextEditPlan args")
			return
		}
		let encodedArgs = argsJSON.base64EncodedString()

		_ = try? await jsBridge.evaluateAsync("Annotations.revertEphemeralReplacements()")
		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }

		let plan: TextEditPlan?
		do {
			let result = try await jsBridge.evaluateAsync("Annotations.computeTextEditPlanEncoded(\"\(encodedArgs)\")")
			if let b64 = result as? String, let data = Data(base64Encoded: b64) {
				if let decoded = try? JSONDecoder().decode(TextEditPlan.self, from: data) {
					plan = decoded
				} else {
					Self.logger.error("saveTextEdit: failed to decode TextEditPlan from computeTextEditPlanEncoded() result")
					plan = nil
				}
			} else {
				Self.logger.error("saveTextEdit: computeTextEditPlanEncoded() returned an unexpected result type or invalid base64")
				plan = nil
			}
		} catch {
			Self.logger.error("saveTextEdit: computeTextEditPlanEncoded() JS call failed: \(error.localizedDescription, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Annotations", sourceID: .annotations, operation: "Applying text edit", error: error)
			plan = nil
		}

		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }

		guard let plan else {
			await applyTextReplacementRulesIfNeeded()
			return
		}

		if plan.status == "overlap" {
			await applyTextReplacementRulesIfNeeded()
			guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }
			presentationDelegate?.presentTextEditOverlapAlert()
			return
		}

		await account.annotations.setAnnotationEditFields(
			annotationID: annotation.annotationID,
			hasHighlight: keepHighlight,
			originalText: originalText,
			replacementText: replacementText
		)

		let shiftedUpdates = plan.shifted
			.sorted { $0.startOffset > $1.startOffset }
			.map { shifted in
				AnnotationReanchorUpdate(
					annotationID: shifted.annotationID,
					startOffset: shifted.startOffset,
					endOffset: shifted.endOffset,
					quoteExact: shifted.quoteExact,
					quotePrefix: shifted.quotePrefix,
					quoteSuffix: shifted.quoteSuffix,
					chapterTitle: shifted.chapterTitle
				)
			}
		await account.annotations.reanchorAnnotations(shiftedUpdates)

		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }
		await loadAndRenderAnnotations()
		await applyTextReplacementRulesIfNeeded()
	}

	private func saveHasHighlightChange(annotation: Annotation, hasHighlight: Bool, account: Account) async {
		let targetArticleID = annotation.articleID
		let targetGeneration = currentGeneration()
		await account.annotations.setAnnotationEditFields(
			annotationID: annotation.annotationID,
			hasHighlight: hasHighlight,
			originalText: annotation.originalText,
			replacementText: annotation.replacementText
		)
		guard isCurrentArticleStillLoaded(articleID: targetArticleID, generation: targetGeneration) else { return }
		await loadAndRenderAnnotations()
		await applyTextReplacementRulesIfNeeded()
	}

	static func deletedAnnotationMetadata(for annotation: Annotation, currentArticle: Article?) -> (title: String?, bookKey: String?) {
		let matchingArticle = currentArticle?.articleID == annotation.articleID ? currentArticle : nil
		let workTitle = matchingArticle?.title
		let bookKey = matchingArticle?.bookKey.isEmpty == false ? matchingArticle?.bookKey : annotation.bookKey
		return (workTitle, bookKey)
	}

	func deleteAnnotation(_ annotation: Annotation, account: Account) {
		let metadata = Self.deletedAnnotationMetadata(for: annotation, currentArticle: currentArticle())
		Task {
			await revertOrUnwrapAnnotationDOM(annotation)
			await account.annotations.deleteAnnotation(annotationID: annotation.annotationID)
			ActivityHistoryRecorder.recordAnnotation(
				annotationID: annotation.annotationID,
				workID: annotation.articleID,
				bookKey: metadata.bookKey,
				action: "deleted",
				excerpt: String(annotation.quoteExact.prefix(120)),
				hasNote: annotation.note != nil,
				title: metadata.title
			)
		}
	}

	func revertOrUnwrapAnnotationDOM(_ annotation: Annotation) async {
		let targetArticleID = annotation.articleID
		let targetGeneration = currentGeneration()
		guard isCurrentArticleStillLoaded(articleID: targetArticleID, generation: targetGeneration) else { return }
		if let originalText = annotation.originalText {
			await persistRevertShift(for: annotation, originalText: originalText)
			guard isCurrentArticleStillLoaded(articleID: targetArticleID, generation: targetGeneration) else { return }
			revertTextEditInDOM(annotation, originalText: originalText)
			await applyTextReplacementRulesIfNeeded()
		} else if let encoded = try? JSONEncoder().encode(annotation.annotationID),
				  let jsLiteral = String(data: encoded, encoding: .utf8) {
			_ = try? await jsBridge.evaluateAsync("Annotations.removeAnnotationHighlight(\(jsLiteral))")
		}
	}

	private func revertTextEditInDOM(_ annotation: Annotation, originalText: String) {
		let args: [String: String] = ["annotationID": annotation.annotationID, "originalText": originalText]
		guard let argsJSON = try? JSONSerialization.data(withJSONObject: args) else { return }
		let encodedArgs = argsJSON.base64EncodedString()

		jsBridge.evaluate("Annotations.revertTextEdit(\"\(encodedArgs)\")") { _, error in
			if let error {
				Self.logger.error("deleteAnnotation: Annotations.revertTextEdit() JS call failed: \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	private func persistRevertShift(for annotation: Annotation, originalText: String) async {
		guard let account = currentArticle()?.account else { return }
		let articleID = annotation.articleID
		let targetGeneration = currentGeneration()

		let others = await account.annotations.fetchAnnotations(forArticleID: articleID)
			.filter { $0.annotationID != annotation.annotationID }
		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }
		let otherPayload = others.map { [
			"annotationID": $0.annotationID,
			"startOffset": $0.startOffset,
			"endOffset": $0.endOffset
		] as [String: Any] }

		let args: [String: Any] = [
			"annotationID": annotation.annotationID,
			"startOffset": annotation.startOffset,
			"originalText": originalText,
			"replacementText": annotation.replacementText ?? "",
			"otherAnnotations": otherPayload,
			"rootSelector": annotation.rootSelector
		]
		guard let argsJSON = try? JSONSerialization.data(withJSONObject: args) else {
			Self.logger.error("deleteAnnotation: failed to serialize computeRevertPlan args")
			return
		}
		let encodedArgs = argsJSON.base64EncodedString()

		_ = try? await jsBridge.evaluateAsync("Annotations.revertEphemeralReplacements()")
		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }

		let plan: TextEditPlan
		do {
			let result = try await jsBridge.evaluateAsync("Annotations.computeRevertPlanEncoded(\"\(encodedArgs)\")")
			guard let b64 = result as? String,
				  let data = Data(base64Encoded: b64),
				  let decoded = try? JSONDecoder().decode(TextEditPlan.self, from: data) else {
				Self.logger.error("deleteAnnotation: computeRevertPlanEncoded() returned an unexpected result")
				return
			}
			plan = decoded
		} catch {
			Self.logger.error("deleteAnnotation: computeRevertPlanEncoded() JS call failed: \(error.localizedDescription, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Annotations", sourceID: .annotations, operation: "Deleting highlight", error: error)
			return
		}

		guard isCurrentArticleStillLoaded(articleID: articleID, generation: targetGeneration) else { return }

		guard plan.status == "ok" else {
			Self.logger.info("deleteAnnotation: revert plan status \(plan.status, privacy: .public); leaving other rows to the quote fallback")
			return
		}

		let shiftedUpdates = plan.shifted
			.sorted { $0.startOffset > $1.startOffset }
			.map { shifted in
				AnnotationReanchorUpdate(
					annotationID: shifted.annotationID,
					startOffset: shifted.startOffset,
					endOffset: shifted.endOffset,
					quoteExact: shifted.quoteExact,
					quotePrefix: shifted.quotePrefix,
					quoteSuffix: shifted.quoteSuffix,
					chapterTitle: shifted.chapterTitle
				)
			}
		await account.annotations.reanchorAnnotations(shiftedUpdates)
	}
}
