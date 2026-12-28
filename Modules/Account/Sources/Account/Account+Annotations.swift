//
//  Account+Annotations.swift
//  Account
//
//  Scoped AccountAnnotationsStore facade for highlights, notes, and text edits.
//

import Foundation
import Articles
import ArticlesDatabase

@MainActor
public final class AccountAnnotationsStore {

	private let account: Account

	init(account: Account) {
		self.account = account
	}

	public func saveAnnotation(_ annotation: Annotation) async {
		await account.database.annotations.saveAnnotation(annotation)
		NotificationCenter.default.post(name: .AnnotationsDidChange, object: account)
	}

	public func deleteAnnotation(annotationID: String) async {
		await account.database.annotations.deleteAnnotation(annotationID: annotationID)
		NotificationCenter.default.post(name: .AnnotationsDidChange, object: account)
	}

	public func updateAnnotationNote(annotationID: String, note: String?) async {
		await account.database.annotations.updateAnnotationNote(annotationID: annotationID, note: note)
		NotificationCenter.default.post(name: .AnnotationsDidChange, object: account)
	}

	public func updateAnnotationColor(annotationID: String, color: Annotation.Color) async {
		await account.database.annotations.updateAnnotationColor(annotationID: annotationID, color: color)
		NotificationCenter.default.post(name: .AnnotationsDidChange, object: account)
	}

	public func markAnnotationOrphaned(annotationID: String, at date: Date) async {
		await account.database.annotations.markAnnotationOrphaned(annotationID: annotationID, at: date)
	}

	public func reanchorAnnotation(
		annotationID: String,
		startOffset: Int,
		endOffset: Int,
		quoteExact: String,
		quotePrefix: String,
		quoteSuffix: String,
		chapterTitle: String?
	) async {
		await account.database.annotations.reanchorAnnotation(
			annotationID: annotationID,
			startOffset: startOffset,
			endOffset: endOffset,
			quoteExact: quoteExact,
			quotePrefix: quotePrefix,
			quoteSuffix: quoteSuffix,
			chapterTitle: chapterTitle
		)
	}

	public func reanchorAnnotations(
		_ updates: [AnnotationReanchorUpdate],
		orphanedIDs: [String] = [],
		orphanedAt: Date = Date()
	) async {
		await account.database.annotations.reanchorAnnotations(updates, orphanedIDs: orphanedIDs, orphanedAt: orphanedAt)
	}

	/// Sets hasHighlight/originalText/replacementText directly (see docs/annotations.md).
	public func setAnnotationEditFields(
		annotationID: String,
		hasHighlight: Bool,
		originalText: String?,
		replacementText: String?
	) async {
		await account.database.annotations.setAnnotationEditFields(
			annotationID: annotationID,
			hasHighlight: hasHighlight,
			originalText: originalText,
			replacementText: replacementText
		)
	}

	public func fetchAnnotations(forArticleID articleID: String) async -> [Annotation] {
		await account.database.annotations.fetchAnnotations(articleID: articleID)
	}

	/// Cross-chapter listing: every annotation for every article sharing this bookKey.
	public func fetchAnnotations(forBookKey bookKey: String) async -> [Annotation] {
		await account.database.annotations.fetchAnnotations(bookKey: bookKey)
	}

	/// Every annotation in this account, unscoped.
	public func fetchAllAnnotations() async -> [Annotation] {
		await account.database.annotations.fetchAllAnnotations()
	}
}

public extension Account {
	/// Scoped facade for highlights, notes, and text-edit annotations.
	var annotations: AccountAnnotationsStore {
		AccountAnnotationsStore(account: self)
	}
}
