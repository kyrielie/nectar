//
//  SmallIconProvider.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 12/16/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import Foundation
import AO3Kit
import Articles
import Account
import RSCore
import Images
import UIKit

@MainActor protocol SmallIconProvider {
	var smallIcon: IconImage? { get }
}

@MainActor extension Account: SmallIconProvider {
	var smallIcon: IconImage? {
		let image = Assets.accountImage(type)
		return IconImage(image)
	}
}

@MainActor extension Feed: SmallIconProvider {
	var smallIcon: IconImage? {
		// Feature request: AO3 feeds get the bundled high-resolution vector
		// mark instead of whatever low-res favicon.ico the site serves.
		// AO3's own feeds don't declare a meaningful per-feed icon -- every
		// AO3 feed's resolved favicon is the same generic, low-res site mark
		// -- so the bundled icon always wins for an AO3 feed, unconditionally,
		// rather than being gated behind "only if the feed has no icon of its
		// own." (An earlier version of this gated on `faviconURL == nil`;
		// that check never actually excluded AO3 feeds in practice --
		// RSSParser never populates faviconURL from feed XML -- so it wasn't
		// the cause of AO3 feeds showing the low-res icon. The real cause was
		// IconImageCache.imageForFeed(_:_:) never calling this property at
		// all for Feed sidebar items; see archiveOfOurOwnBundledIcon below.)
		if let icon = archiveOfOurOwnBundledIcon {
			return icon
		}
		if let iconImage = FaviconDownloader.shared.favicon(for: self.iconRequest) {
			return iconImage
		}
		return FaviconGenerator.shared.favicon(self)
	}

	/// The bundled AO3 mark, if this feed is an AO3 feed -- `nil` for every
	/// other feed. Split out from `smallIcon` so `IconImageCache.imageForFeed`
	/// can check it directly: that method has its own icon-resolution order
	/// for `Feed` and never calls `smallIcon` (that's only reached for
	/// non-`Feed` `SmallIconProvider`s, e.g. `PseudoFeed`/`Folder`), so
	/// without this, AO3's bundled icon was unreachable from the feed
	/// list/timeline rows that actually render feed icons.
	var archiveOfOurOwnBundledIcon: IconImage? {
		guard isArchiveOfOurOwnFeed else { return nil }
		return Self.archiveOfOurOwnIcon
	}

	/// Any recognized AO3 host (`AO3Link.recognizedHosts`) on either
	/// `homePageURL` or `url`. Previously an exact match on
	/// `archiveofourown.org` plus a `*.archiveofourown.org` suffix rule,
	/// deliberately narrower than `AO3Link.recognizedHosts` (which also
	/// covers mirror/legacy domains like archiveofourown.com/.net and the
	/// raw IP addresses) -- widened to the same allowlist every other AO3
	/// host check in this codebase now uses, since there's no longer a
	/// reason for a feed's icon rule to recognize a narrower set of AO3
	/// hosts than everything else does. The suffix rule is dropped in
	/// favor of the exact allowlist: a subdomain outside the AO3-declared
	/// list (which `download.`/`insecure.`/`secure.` all already are, and
	/// so already matched under the old suffix rule too) no longer
	/// matches unless `AO3Link.recognizedHosts` is updated to include it.
	private var isArchiveOfOurOwnFeed: Bool {
		for candidate in [homePageURL, url] {
			guard let candidate, let candidateURL = URL(string: candidate) else { continue }
			if AO3Link.isAO3Host(candidateURL) {
				return true
			}
		}
		return false
	}

	static let archiveOfOurOwnIcon: IconImage? = {
		guard let image = UIImage(named: "archiveOfOurOwnFeedIcon") else { return nil }
		return IconImage(image, isBackgroundSuppressed: true)
	}()
}

@MainActor extension Folder: SmallIconProvider {
	var smallIcon: IconImage? {
		if let customIcon = AppDefaults.shared.customIcon(for: self), let image = CustomIconRenderer.iconImage(for: customIcon) {
			return image
		}
		return Assets.Images.mainFolder
	}
}

/// Which image the reader's `nnwimageicon:` avatar uses for an article (a theme opts in
/// with `data-nnw-keep`; see docs/nnwtheme-format.md). Kept separate from
/// `IconImageCache.imageForArticle`, so timeline and feed-row icons are unchanged.
enum ArticleAvatarChoice {

	/// True when the article's own link is on a recognized AO3 host. Ambrosia items link to
	/// AO3 works while their feed URL is the Ambrosia server, so the feed-level AO3 rule
	/// does not reach them.
	static func usesAO3Mark(articleLink: String?) -> Bool {
		guard let articleLink, let url = URL(string: articleLink) else {
			return false
		}
		return AO3Link.isAO3Host(url)
	}
}
