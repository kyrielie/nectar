//
//  ReaderJSBridge.swift
//  Nectar
//

import Foundation
import os
import WebKit

/// Centralizes JavaScript evaluation for WebViewController, providing structured
/// `callAsyncJavaScript` argument passing (avoiding manual string escaping) and
/// stale-article / load-generation guards across async suspension points.
@MainActor final class ReaderJSBridge {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ReaderJSBridge")

	private let webViewProvider: () -> WKWebView?
	private let currentArticleIDProvider: () -> String?
	private let currentGenerationProvider: () -> Int

	init(
		webView: @escaping () -> WKWebView?,
		currentArticleID: @escaping () -> String?,
		currentGeneration: @escaping () -> Int
	) {
		self.webViewProvider = webView
		self.currentArticleIDProvider = currentArticleID
		self.currentGenerationProvider = currentGeneration
	}

	func isCurrent(articleID: String, generation: Int) -> Bool {
		currentArticleIDProvider() == articleID && currentGenerationProvider() == generation
	}

	func evaluate(_ script: String, completion: (@MainActor @Sendable (Any?, Error?) -> Void)? = nil) {
		webViewProvider()?.evaluateJavaScript(script, completionHandler: completion)
	}

	@discardableResult
	func evaluateAsync(_ script: String) async throws -> Any? {
		guard let webView = webViewProvider() else {
			return nil
		}
		return try await webView.evaluateJavaScript(script)
	}

	@discardableResult
	func callAsync(
		_ functionBody: String,
		arguments: [String: Any] = [:]
	) async throws -> Any? {
		guard let webView = webViewProvider() else {
			return nil
		}
		return try await webView.callAsyncJavaScript(
			functionBody,
			arguments: arguments,
			in: nil,
			contentWorld: .page
		)
	}

	@discardableResult
	func callAsyncIfCurrent(
		articleID: String,
		generation: Int,
		_ functionBody: String,
		arguments: [String: Any] = [:]
	) async throws -> Any? {
		guard isCurrent(articleID: articleID, generation: generation) else {
			return nil
		}
		return try await callAsync(functionBody, arguments: arguments)
	}

	func scrollToAnnotation(annotationID: String) {
		let targetArticleID = currentArticleIDProvider()
		let targetGeneration = currentGenerationProvider()
		Task { @MainActor [weak self] in
			guard let self else { return }
			if let targetArticleID, !self.isCurrent(articleID: targetArticleID, generation: targetGeneration) {
				return
			}
			do {
				_ = try await self.callAsync(
					"Annotations.scrollToAnnotation(annotationID)",
					arguments: ["annotationID": annotationID]
				)
			} catch {
				Self.logger.error("scrollToAnnotation: Annotations.scrollToAnnotation() JS call failed: \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	func updateAnnotationColor(
		annotationID: String,
		colorRawValue: String,
		articleID: String,
		generation: Int
	) async throws {
		_ = try await callAsyncIfCurrent(
			articleID: articleID,
			generation: generation,
			"Annotations.updateAnnotationColor(annotationID, color)",
			arguments: [
				"annotationID": annotationID,
				"color": colorRawValue
			]
		)
	}

}
