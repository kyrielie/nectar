//
//  UnreadNavigator.swift
//  Nectar
//

import UIKit
import SwiftUI
import UserNotifications
import SafariServices
import os
import RSCore
import RSWeb
import RSTree
import Account
import Articles
import ArticlesDatabase
import AO3Kit

@MainActor enum UnreadNavigator {}

extension SceneCoordinator {

	// MARK: Select Prev Unread

	@discardableResult
	func selectPrevUnreadArticleInTimeline() -> Bool {
		let startingRow: Int = {
			if let articleRow = currentArticleRow {
				return articleRow
			} else {
				return articles.count - 1
			}
		}()

		return selectPrevArticleInTimeline(startingRow: startingRow)
	}

	func selectPrevArticleInTimeline(startingRow: Int) -> Bool {

		guard startingRow >= 0 else {
			return false
		}

		for i in (0...startingRow).reversed() {
			let article = articles[i]
			if !article.status.read {
				selectArticle(article)
				return true
			}
		}

		return false

	}

	func selectPrevUnreadFeedFetcher() {

		let indexPath: IndexPath = {
			if currentFeedIndexPath == nil {
				return IndexPath(row: 0, section: 0)
			} else {
				return currentFeedIndexPath!
			}
		}()

		// Increment or wrap around the IndexPath
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0, indexPath.section < numberOfSections else {
			return
		}
		let nextIndexPath: IndexPath = {
			if indexPath.row - 1 < 0 {
				if indexPath.section - 1 < 0 {
					let lastSection = numberOfSections - 1
					let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[lastSection])
					return IndexPath(row: count - 1, section: lastSection)
				} else {
					let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[indexPath.section - 1])
					return IndexPath(row: count - 1, section: indexPath.section - 1)
				}
			} else {
				return IndexPath(row: indexPath.row - 1, section: indexPath.section)
			}
		}()

		if selectPrevUnreadFeedFetcher(startingWith: nextIndexPath) {
			return
		}
		let lastSection = numberOfSections - 1
		let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[lastSection])
		let maxIndexPath = IndexPath(row: count - 1, section: lastSection)
		selectPrevUnreadFeedFetcher(startingWith: maxIndexPath)

	}

	@discardableResult
	func selectPrevUnreadFeedFetcher(startingWith indexPath: IndexPath) -> Bool {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0 else { return false }
		let startSection = min(indexPath.section, numberOfSections - 1)
		for i in (0...startSection).reversed() {
			let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[i])
			guard count > 0 else { continue }
			let startingRow = (indexPath.section == i) ? min(indexPath.row, count - 1) : (count - 1)
			guard startingRow >= 0 else { continue }
			for j in (0...startingRow).reversed() {
				let prevIndexPath = IndexPath(row: j, section: i)
				guard let node = nodeFor(prevIndexPath), let unreadCountProvider = node.representedObject as? UnreadCountProvider else {
					assertionFailure()
					return true
				}

				if isExpanded(node) {
					continue
				}

				if unreadCountProvider.unreadCount > 0 {
					selectSidebarItem(indexPath: prevIndexPath, animations: [.scroll, .navigation])
					return true
				}

			}

		}

		return false

	}

	// MARK: Select Next Unread

	@discardableResult
	func selectFirstUnreadArticleInTimeline() -> Bool {
		return selectNextArticleInTimeline(startingRow: 0, animated: true)
	}

	@discardableResult
	func selectNextUnreadArticleInTimeline() -> Bool {
		let startingRow: Int = {
			if let articleRow = currentArticleRow {
				return articleRow + 1
			} else {
				return 0
			}
		}()

		return selectNextArticleInTimeline(startingRow: startingRow, animated: false)
	}

	func selectNextArticleInTimeline(startingRow: Int, animated: Bool) -> Bool {

		guard startingRow < articles.count else {
			return false
		}

		for i in startingRow..<articles.count {
			let article = articles[i]
			if !article.status.read {
				selectArticle(article, animations: [.scroll, .navigation])
				return true
			}
		}

		return false

	}

	func selectNextUnreadFeed(completion: @escaping () -> Void) {

		let indexPath: IndexPath = {
			if currentFeedIndexPath == nil {
				return IndexPath(row: -1, section: 0)
			} else {
				return currentFeedIndexPath!
			}
		}()

		// Increment or wrap around the IndexPath
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0, indexPath.section < numberOfSections else {
			completion()
			return
		}
		let nextIndexPath: IndexPath = {
			let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[indexPath.section])
			if indexPath.row + 1 >= count {
				if indexPath.section + 1 >= numberOfSections {
					return IndexPath(row: 0, section: 0)
				} else {
					return IndexPath(row: 0, section: indexPath.section + 1)
				}
			} else {
				return IndexPath(row: indexPath.row + 1, section: indexPath.section)
			}
		}()

		selectNextUnreadFeed(startingWith: nextIndexPath) { found in
			if !found {
				self.selectNextUnreadFeed(startingWith: IndexPath(row: 0, section: 0)) { _ in
					completion()
				}
			} else {
				completion()
			}
		}

	}

	func selectNextUnreadFeed(startingWith indexPath: IndexPath, completion: @escaping (Bool) -> Void) {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0, indexPath.section < numberOfSections else {
			completion(false); return
		}
		for i in indexPath.section..<numberOfSections {
			let startingRow = (indexPath.section == i) ? max(0, indexPath.row) : 0
			let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[i])
			guard count > 0, startingRow < count else { continue }
			for j in startingRow..<count {
				let nextIndexPath = IndexPath(row: j, section: i)
				guard let node = nodeFor(nextIndexPath), let unreadCountProvider = node.representedObject as? UnreadCountProvider else {
					assertionFailure(); completion(false); return
				}

				if isExpanded(node) {
					continue
				}

				if unreadCountProvider.unreadCount > 0 {
					selectSidebarItem(indexPath: nextIndexPath, animations: [.scroll, .navigation], deselectArticle: false) {
						self.currentArticle = nil
						completion(true)
					}
					return
				}

			}

		}

		completion(false)

	}

}
