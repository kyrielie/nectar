//
//  MainTimelineModernViewController+AO3Pagination.swift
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

// MARK: - AO3 "load more results" footer (Workstream D)

extension MainTimelineModernViewController {

	/// Recomputes the footer's visibility/content for the current
	/// `coordinator?.timelineFeed`. Called from `applyChanges`'s
	/// completion, which fires on every article-list reload -- including a
	/// feed switch, since switching feeds always ends in a fresh
	/// `applyChanges` call for the new feed's articles.
	func updateAO3LoadMoreFooter() {
		guard let feed = timelineFeed as? Feed, feed.isAO3SearchResultsFeed else {
			ao3LoadMoreState = .hidden
			ao3LoadMoreFooterView?.state = .hidden
			return
		}

		if ao3LoadMoreInFlightFeedIDs.contains(feed.feedID) {
			ao3LoadMoreState = .loading
		} else if ao3LoadMoreState == .hidden || ao3LoadMoreState == .loading {
			// First time this footer is shown for this feed this session (or switched
			// away from another feed whose fetch is still in flight) -- hasNextPage
			// isn't persisted (see AO3SearchResultsPaginator's own doc comment on why),
			// so default to the enabled "Load more results" state rather than guessing
			// "no more".
			ao3LoadMoreState = .loadMore
		}
		applyAO3LoadMoreFooterVisibility()
	}

	/// Withholds the footer's real state (loadMore/loading/noMoreResults/
	/// error) from the footer view itself until the collection view is
	/// actually scrolled to (or within
	/// ao3LoadMoreBottomProximityThreshold of) its own bottom. The footer
	/// is a genuine in-flow section footer, not a floating overlay -- on a
	/// results page short enough to fit on screen without scrolling, it
	/// would otherwise render immediately below the last card with
	/// nothing to scroll past, reachable (and easy to tap by accident)
	/// before the user has actually gotten to the end of the list. This
	/// is called both from updateAO3LoadMoreFooter (state changes) and
	/// from scrollViewDidScroll (position changes), since either can flip
	/// whether the real state should be showing.
	func applyAO3LoadMoreFooterVisibility() {
		guard ao3LoadMoreState != .hidden else {
			ao3LoadMoreFooterView?.state = .hidden
			return
		}
		ao3LoadMoreFooterView?.state = isCollectionViewScrolledNearBottom ? ao3LoadMoreState : .hidden
	}

	var isCollectionViewScrolledNearBottom: Bool {
		guard let collectionView else { return false }
		let bottomEdge = collectionView.contentOffset.y + collectionView.bounds.height - collectionView.adjustedContentInset.bottom
		return bottomEdge >= collectionView.contentSize.height - ao3LoadMoreBottomProximityThreshold
	}

	func loadMoreAO3SearchResults() {
		guard let feed = timelineFeed as? Feed, let account = feed.account, !ao3LoadMoreInFlightFeedIDs.contains(feed.feedID) else {
			return
		}

		let feedID = feed.feedID
		ao3LoadMoreInFlightFeedIDs.insert(feedID)
		ao3LoadMoreState = .loading
		ao3LoadMoreFooterView?.state = .loading

		Task { @MainActor [weak self] in
			guard let self else { return }
			defer {
				self.ao3LoadMoreInFlightFeedIDs.remove(feedID)
			}
			let outcome = await AO3SearchResultsPaginator.loadNextPage(for: feed, account: account)
			guard (self.timelineFeed as? Feed) === feed else { return }

			switch outcome {
			case .loaded(_, let hasNextPage):
				self.ao3LoadMoreState = hasNextPage ? .loadMore : .noMoreResults
			case .noResults:
				self.ao3LoadMoreState = .noMoreResults
			case .cloudflareChallenge(let challengedURL):
				// Opt-in prompt (Workstream C), same as the add-feed flow --
				// never presents the WKWebView automatically.
				self.presentAO3LoadMoreVerificationPrompt(challengedURL: challengedURL, feed: feed, account: account)
				self.ao3LoadMoreState = .error(AO3FetchFailure.challenge.localizedMessage)
			case .registrationRequired, .rateLimited, .notSignedIn, .filtersNotApplied, .networkError:
				if let failure = outcome.failure {
					self.ao3LoadMoreState = .error(failure.localizedMessage)
				}
			}
			self.ao3LoadMoreFooterView?.state = self.ao3LoadMoreState
		}
	}

	func presentAO3LoadMoreVerificationPrompt(challengedURL: URL, feed: Feed, account: Account) {
		let alert = UIAlertController(
			title: NSLocalizedString("AO3 Needs Verification", comment: "AO3 Cloudflare challenge prompt title"),
			message: NSLocalizedString("AO3 needs you to verify you're not a bot before more results can load. Verify now?", comment: "AO3 Cloudflare challenge prompt message"),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Not Now", comment: "Decline AO3 verification"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Verify", comment: "Accept AO3 verification"), style: .default) { [weak self] _ in
			guard let self else { return }
			let feedID = feed.feedID
			guard !self.ao3LoadMoreInFlightFeedIDs.contains(feedID) else { return }
			self.ao3LoadMoreInFlightFeedIDs.insert(feedID)
			self.ao3LoadMoreState = .loading
			self.ao3LoadMoreFooterView?.state = .loading
			Task { @MainActor [weak self] in
				guard let self else { return }
				defer {
					self.ao3LoadMoreInFlightFeedIDs.remove(feedID)
				}
				let coordinator = AO3SearchResultsFetchCoordinator()
				let nextPage = AO3SearchResultsPaginator.nextPageToFetch(fetchedPages: feed.ao3SearchFetchedPages ?? [])
				let outcome = await coordinator.presentSolverAndRetry(challengedURL: challengedURL, feedURL: feed.url, feed: feed, account: account, advancePageTo: nextPage, updatesFeedName: false, presentingViewController: self)
				guard (self.timelineFeed as? Feed) === feed else { return }
				switch outcome {
				case .imported(_, let hasNextPage, _):
					self.ao3LoadMoreState = hasNextPage ? .loadMore : .noMoreResults
				case .noResults:
					self.ao3LoadMoreState = .noMoreResults
				case .needsVerification, .cancelled:
					self.ao3LoadMoreState = .loadMore
				case .failed(let failure):
					self.ao3LoadMoreState = .error(failure.localizedMessage)
				}
				self.ao3LoadMoreFooterView?.state = self.ao3LoadMoreState
			}
		})
		present(alert, animated: true)
	}
}

/// Footer states: hidden (non-AO3-search feed), "Load more results"
/// (enabled -- hasNextPage true or unknown, since hasNextPage isn't
/// persisted across relaunches), spinner (fetch in flight), "No more
/// results" (disabled, last outcome had hasNextPage false or .noResults),
/// error (reuses the same message strings
/// LocalAccountRefresher.fetchAndImportAO3SearchResults already produces
/// for rate-limit/registration/Cloudflare, deliberately reusing that copy
/// rather than writing new strings for the same underlying failures).
final class AO3LoadMoreFooterView: UICollectionReusableView {

	enum State: Equatable {
		case hidden
		case loadMore
		case loading
		case noMoreResults
		case error(String)
	}

	var onLoadMoreTapped: (() -> Void)?

	var state: State = .hidden {
		didSet {
			guard state != oldValue else { return }
			configure(for: state)
		}
	}

	let label = UILabel()
	let spinner = UIActivityIndicatorView(style: .medium)
	let button = UIButton(type: .system)

	override init(frame: CGRect) {
		super.init(frame: frame)

		label.font = .preferredFont(forTextStyle: .footnote)
		label.textColor = .secondaryLabel
		label.textAlignment = .center

		button.setTitle(NSLocalizedString("Load more results", comment: "AO3 load more results button"), for: .normal)
		button.addTarget(self, action: #selector(tapped), for: .touchUpInside)

		spinner.hidesWhenStopped = true

		for view in [label, spinner, button] {
			view.translatesAutoresizingMaskIntoConstraints = false
			addSubview(view)
			NSLayoutConstraint.activate([
				view.centerXAnchor.constraint(equalTo: centerXAnchor),
				view.centerYAnchor.constraint(equalTo: centerYAnchor),
				view.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
				view.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)
			])
		}

		configure(for: .hidden)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	@objc private func tapped() {
		onLoadMoreTapped?()
	}

	func configure(for state: State) {
		label.isHidden = true
		spinner.stopAnimating()
		button.isHidden = true

		switch state {
		case .hidden:
			break
		case .loadMore:
			button.isHidden = false
			button.isEnabled = true
		case .loading:
			spinner.startAnimating()
		case .noMoreResults:
			label.isHidden = false
			label.text = NSLocalizedString("No more results", comment: "AO3 load more: no more results")
		case .error(let message):
			label.isHidden = false
			label.text = message
		}

		invalidateIntrinsicContentSize()
	}

	override var intrinsicContentSize: CGSize {
		state == .hidden ? .zero : CGSize(width: UIView.noIntrinsicMetric, height: 44)
	}
}
