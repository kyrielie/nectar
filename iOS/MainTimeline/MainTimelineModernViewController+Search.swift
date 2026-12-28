//
//  MainTimelineModernViewController+Search.swift
//  Nectar
//

import AO3Kit
import UIKit
import SwiftUI
import SafariServices
import os
import WebKit
import RSCore
import RSWeb
import HTMLMetadata
import Account
import Articles
import Images

extension MainTimelineModernViewController: UISearchControllerDelegate {

	func willPresentSearchController(_ searchController: UISearchController) {
		coordinator?.beginSearching()
		searchController.searchBar.showsScopeBar = true
	}

	func willDismissSearchController(_ searchController: UISearchController) {
		searchDebounceTask?.cancel()
		searchDebounceTask = nil
		coordinator?.endSearching()
		searchController.searchBar.showsScopeBar = false
		// Async to avoid an iOS 26 UINavigationBar crash during the search-bar dismissal transition.
		DispatchQueue.main.async {
			self.updateToolbar()
		}
	}

}

extension MainTimelineModernViewController: UISearchResultsUpdating {

	func updateSearchResults(for searchController: UISearchController) {
		searchDebounceTask?.cancel()
		let query = searchController.searchBar.text ?? ""
		let searchScope = SearchScope(rawValue: searchController.searchBar.selectedScopeButtonIndex) ?? .timeline
		if query.count < 3 {
			searchArticles(query, searchScope)
			return
		}
		searchDebounceTask = Task { @MainActor [weak self] in
			try? await Task.sleep(nanoseconds: 150_000_000)
			guard !Task.isCancelled, let self else {
				return
			}
			self.searchArticles(query, searchScope)
		}
	}

}

extension MainTimelineModernViewController: UISearchBarDelegate {
	func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
		searchDebounceTask?.cancel()
		let searchScope = SearchScope(rawValue: selectedScope) ?? .timeline
		searchArticles(searchBar.text ?? "", searchScope)
	}
}
