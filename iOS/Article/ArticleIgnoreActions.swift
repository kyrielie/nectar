//
//  ArticleIgnoreActions.swift
//  NetNewsWire
//
//  "Ignore This Work" and "Ignore Author" for the article that is open in the
//  reader. Shared by the reader's press-and-hold context menu
//  (WebViewController.ignoreActions()) and the toolbar's Ignore function
//  (ArticleViewController), so both offer the same rows, copy and confirmations.
//

import UIKit
import AO3Kit
import Account
import Articles
import ArticlesDatabase

@MainActor
enum ArticleIgnoreActions {

	/// Whether `article` is a single AO3 work, the only kind the ignore rules apply
	/// to. Anything else gets no actions.
	static func isAvailable(for article: Article?) -> Bool {
		guard let article else {
			return false
		}
		return AO3FetchPolicy.workID(fromBookKey: article.bookKey) != nil
	}

	/// "Ignore This Work" and "Ignore Author" for an AO3 work; empty for anything else.
	/// Adds rules to the account's Tag & Metadata Blacklist.
	static func actions(for article: Article?, presenter: UIViewController) -> [UIAction] {
		guard let article,
			  let account = article.account,
			  let workID = AO3FetchPolicy.workID(fromBookKey: article.bookKey) else {
			return []
		}

		var actions = [UIAction]()
		let workTitle = article.title
		actions.append(UIAction(title: NSLocalizedString("Ignore This Work", comment: "Command: blacklist this AO3 work"), image: UIImage(systemName: "eye.slash")) { [weak presenter] _ in
			guard let presenter else { return }
			confirmIgnoreWork(id: workID, title: workTitle, account: account, presenter: presenter)
		})

		let authorNames = (article.authors ?? [])
			.compactMap { author -> String? in
				let trimmed = author.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				return trimmed.isEmpty ? nil : trimmed
			}
			.sorted()

		for name in authorNames {
			let title: String
			if authorNames.count > 1 {
				title = String(format: NSLocalizedString("Ignore Author: %@", comment: "Command: blacklist this AO3 author; %@ is the author's name"), name)
			} else {
				title = NSLocalizedString("Ignore Author", comment: "Command: blacklist this AO3 author")
			}
			actions.append(UIAction(title: title, image: UIImage(systemName: "person.crop.circle.badge.xmark")) { [weak presenter] _ in
				guard let presenter else { return }
				confirmIgnoreAuthor(name: name, account: account, presenter: presenter)
			})
		}
		return actions
	}

	private static func confirmIgnoreWork(id: String, title: String?, account: Account, presenter: UIViewController) {
		let message = Account.keepProtectedWorksVisible
			? NSLocalizedString("This work will be hidden in your library (unless starred, loved, started, or annotated). You can undo this in Settings under Tag & Metadata Blacklist.", comment: "Ignore work confirmation message (protected works visible)")
			: NSLocalizedString("This work will be hidden in your library. You can undo this in Settings under Tag & Metadata Blacklist.", comment: "Ignore work confirmation message")
		let alert = UIAlertController(title: NSLocalizedString("Ignore This Work?", comment: "Ignore work confirmation title"), message: message, preferredStyle: .alert)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Ignore Work", comment: "Command"), style: .destructive) { _ in
			Task {
				await account.addTagIgnoreRuleAsync(kind: .work, value: id, label: title)
			}
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel button"), style: .cancel))
		presenter.present(alert, animated: true)
	}

	private static func confirmIgnoreAuthor(name: String, account: Account, presenter: UIViewController) {
		let message = Account.keepProtectedWorksVisible
			? NSLocalizedString("Works by this author will be hidden in your library (unless starred, loved, started, or annotated). You can undo this in Settings under Tag & Metadata Blacklist.", comment: "Ignore author confirmation message (protected works visible)")
			: NSLocalizedString("Works by this author will be hidden in your library. You can undo this in Settings under Tag & Metadata Blacklist.", comment: "Ignore author confirmation message")
		let alert = UIAlertController(title: NSLocalizedString("Ignore This Author?", comment: "Ignore author confirmation title"), message: message, preferredStyle: .alert)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Ignore Author", comment: "Command"), style: .destructive) { _ in
			Task {
				await account.addTagIgnoreRuleAsync(kind: .author, value: name, label: name)
			}
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel button"), style: .cancel))
		presenter.present(alert, animated: true)
	}
}
