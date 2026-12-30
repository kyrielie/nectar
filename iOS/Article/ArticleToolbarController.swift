//
//  ArticleToolbarController.swift
//  Nectar
//
//  Toolbar layout, overflow menu construction, item state updates, and
//  appearance styling for ArticleViewController.
//

import UIKit
import Articles
import Account
import AO3Kit
import ArticleTheming
import ReadingTime

@MainActor enum ArticleToolbarController {

	static func refresh(_ controller: ArticleViewController) {
		controller.updateUI()
	}

	static func applyStyle(to controller: ArticleViewController) {
		controller.applyToolbarStyle()
	}

}

extension ArticleViewController {

	/// The live UIBarButtonItem instance(s) `function` contributes on
	/// `bar` specifically -- see the "Cross-bar duplicate support"
	/// section above for why this is no longer a single shared instance
	/// per function. .prevNext returns two items on either bar (order
	/// per-bar, matching items(for:on:)'s pre-existing convention);
	/// every other function returns exactly one.
	func barButtonItemInstances(for function: ToolbarFunction, on bar: ToolbarBar) -> [UIBarButtonItem] {
		switch (function, bar) {
		case (.theme, .top): return [themeBarButtonItem]
		case (.theme, .bottom): return [themeBottomBarButtonItem]
		case (.tableOfContents, .top): return [tableOfContentsBarButtonItem]
		case (.tableOfContents, .bottom): return [tableOfContentsBottomBarButtonItem]
		case (.find, .top): return [findInArticleBarButtonItem]
		case (.find, .bottom): return [findInArticleBottomBarButtonItem]
		case (.prevNext, .top): return [nextArticleBarButtonItem, prevArticleBarButtonItem]
		case (.prevNext, .bottom): return [prevArticleBottomBarButtonItem, nextArticleBottomBarButtonItem]
		case (.lock, .top): return [lockBarButtonItem]
		case (.lock, .bottom): return [lockBottomBarButtonItem]
		case (.annotations, .top): return [annotationsBarButtonItem]
		case (.annotations, .bottom): return [annotationsBottomBarButtonItem]
		case (.settings, .top): return [settingsBarButtonItem]
		case (.settings, .bottom): return [settingsBottomBarButtonItem]
		case (.checkForUpdates, .top): return [checkForUpdatesBarButtonItem]
		case (.checkForUpdates, .bottom): return [checkForUpdatesBottomBarButtonItem]
		case (.read, .top): return [readTopBarButtonItem]
		case (.read, .bottom): return [readBarButtonItem]
		case (.star, .top): return [starTopBarButtonItem]
		case (.star, .bottom): return [starBarButtonItem]
		case (.heart, .top): return [heartBarButtonItem]
		case (.heart, .bottom): return [heartBottomBarButtonItem]
		case (.nextUnread, .top): return [nextUnreadTopBarButtonItem]
		case (.nextUnread, .bottom): return [nextUnreadBarButtonItem]
		case (.action, .top): return [actionTopBarButtonItem]
		case (.action, .bottom): return [actionBarButtonItem]
		case (.scrollBack, .top): return [scrollBackBarButtonItem]
		case (.scrollBack, .bottom): return [scrollBackBottomBarButtonItem]
		case (.scrollToTop, .top): return [scrollToTopBarButtonItem]
		case (.scrollToTop, .bottom): return [scrollToTopBottomBarButtonItem]
		case (.scrollToBottom, .top): return [scrollToBottomBarButtonItem]
		case (.scrollToBottom, .bottom): return [scrollToBottomBottomBarButtonItem]
		case (.readingTimeRemaining, .top): return [readingTimeRemainingBarButtonItem]
		case (.readingTimeRemaining, .bottom): return [readingTimeRemainingBottomBarButtonItem]
		case (.readingStats, .top): return [readingStatsBarButtonItem]
		case (.readingStats, .bottom): return [readingStatsBottomBarButtonItem]
		case (.ignore, .top): return [ignoreBarButtonItem]
		case (.ignore, .bottom): return [ignoreBottomBarButtonItem]
		case (.workInfo, .top): return [workInfoBarButtonItem]
		case (.workInfo, .bottom): return [workInfoBottomBarButtonItem]
		case (.hideAuthorStyle, .top): return [hideAuthorStyleBarButtonItem]
		case (.hideAuthorStyle, .bottom): return [hideAuthorStyleBottomBarButtonItem]
		case (.textReplacement, .top): return [textReplacementBarButtonItem]
		case (.textReplacement, .bottom): return [textReplacementBottomBarButtonItem]
		}
	}

	/// Every live instance of `function` across both bars -- used
	/// wherever a single mutation (image, accLabelText, isEnabled) must
	/// stay in sync across whichever bar(s) currently show that
	/// function, e.g. updateUI(), toggleLoved(_:), toggleGesturesLocked(_:).
	/// Deduplicates the handful of functions whose top/bottom instance
	/// is the *same* object (theme, find, tableOfContents, lock,
	/// annotations, settings, checkForUpdates, heart -- these have no
	/// separate top/bottom sibling since nothing in updateUI() mutates
	/// them per-bar today) so a caller doesn't set a property on the
	/// same instance twice.
	func allBarButtonItemInstances(for function: ToolbarFunction) -> [UIBarButtonItem] {
		let items = barButtonItemInstances(for: function, on: .top) + barButtonItemInstances(for: function, on: .bottom)
		var seen = Set<ObjectIdentifier>()
		return items.filter { seen.insert(ObjectIdentifier($0)).inserted }
	}

	/// .prevNext's two instances-per-bar have independent isEnabled
	/// state (coordinator.isPrevArticleAvailable/isNextArticleAvailable
	/// are not the same value), unlike every other duplicated function
	/// above -- so unlike allBarButtonItemInstances(for:), these two
	/// pick out just the prev-labeled or just the next-labeled item on
	/// each bar rather than sweeping the whole (function, isEnabled)
	/// pair together.
	var allPrevArticleBarButtonItems: [UIBarButtonItem] { [prevArticleBarButtonItem, prevArticleBottomBarButtonItem] }
	var allNextArticleBarButtonItems: [UIBarButtonItem] { [nextArticleBarButtonItem, nextArticleBottomBarButtonItem] }

	func updateUI() {

		guard isViewLoaded else {
			return
		}
		updateReadingTimeItems()

		guard let article = article else {
			allBarButtonItemInstances(for: .nextUnread).forEach { $0.isEnabled = false }
			allPrevArticleBarButtonItems.forEach { $0.isEnabled = false }
			allNextArticleBarButtonItems.forEach { $0.isEnabled = false }
			allBarButtonItemInstances(for: .read).forEach { $0.isEnabled = false }
			allBarButtonItemInstances(for: .star).forEach { $0.isEnabled = false }
			allBarButtonItemInstances(for: .heart).forEach { $0.isEnabled = false }
			allBarButtonItemInstances(for: .action).forEach { $0.isEnabled = false }
			allBarButtonItemInstances(for: .checkForUpdates).forEach { $0.isEnabled = false }
			updateIgnoreItems()
			updateHideAuthorStyleItems()
			updateTextReplacementItems()
			rebuildOverflowMenu(for: .top)
			rebuildOverflowMenu(for: .bottom)
			return
		}

		allBarButtonItemInstances(for: .nextUnread).forEach { $0.isEnabled = coordinator.isNextUnreadAvailable }
		allPrevArticleBarButtonItems.forEach { $0.isEnabled = coordinator.isPrevArticleAvailable }
		allNextArticleBarButtonItems.forEach { $0.isEnabled = coordinator.isNextArticleAvailable }
		allBarButtonItemInstances(for: .read).forEach { $0.isEnabled = true }
		allBarButtonItemInstances(for: .star).forEach { $0.isEnabled = true }
		allBarButtonItemInstances(for: .heart).forEach { $0.isEnabled = true }

		let permalinkPresent = article.preferredLink != nil
		allBarButtonItemInstances(for: .action).forEach { $0.isEnabled = permalinkPresent }

		if article.status.read {
			allBarButtonItemInstances(for: .read).forEach {
				$0.image = Assets.Images.circleOpen
				$0.isEnabled = article.isAvailableToMarkUnread
				$0.accLabelText = NSLocalizedString("Mark Work Unread", comment: "Mark Article Unread")
			}
		} else {
			allBarButtonItemInstances(for: .read).forEach {
				$0.image = Assets.Images.circleClosed
				$0.isEnabled = true
				$0.accLabelText = NSLocalizedString("Selected - Mark Work Unread", comment: "Selected - Mark Article Unread")
			}
		}

		if article.status.starred {
			allBarButtonItemInstances(for: .star).forEach {
				$0.image = Assets.Images.starClosed
				$0.accLabelText = NSLocalizedString("Selected - Read Later", comment: "Selected - Read Later")
			}
		} else {
			allBarButtonItemInstances(for: .star).forEach {
				$0.image = Assets.Images.starOpen
				$0.accLabelText = NSLocalizedString("Read Later", comment: "Read Later")
			}
		}

		if article.status.loved {
			allBarButtonItemInstances(for: .heart).forEach {
				$0.image = Assets.Images.heartClosed
				$0.accLabelText = NSLocalizedString("Selected - Loved", comment: "Selected - Loved")
			}
		} else {
			allBarButtonItemInstances(for: .heart).forEach {
				$0.image = Assets.Images.heartOpen
				$0.accLabelText = NSLocalizedString("Loved", comment: "Loved")
			}
		}

		// Per-article eligibility for the top-toolbar Check for Updates
		// button -- unlike the other top-toolbar toggles (theme/table of
		// contents/find/prevNext/lock/annotations/settings), which only
		// depend on a static AppDefaults toggle, this one also depends on
		// AO3FetchPolicy.canCheckForUpdates(for:), which varies per
		// article and isn't re-evaluated by rightBarButtonItems() itself.
		// Always-reserved-slot approach (shown, disabled, for an ineligible
		// article) rather than vanishing entirely -- consistent with
		// actionBarButtonItem's isEnabled-toggling shape just above, and
		// keeps which icons occupy the top bar's slots stable article to
		// article.
		if AppDefaults.shared.isToolbarFunctionEnabled(.checkForUpdates, on: .top) || AppDefaults.shared.isToolbarFunctionEnabled(.checkForUpdates, on: .bottom) {
			let eligible = AO3FetchPolicy.canCheckForUpdates(for: article)
			allBarButtonItemInstances(for: .checkForUpdates).forEach { $0.isEnabled = eligible && AO3FetchPolicy.isNetworkRequestAllowed(for: article) }
		}

		// .scrollBack's availability is session-live state (WebViewController.
		// scrollJumpHistory), not per-article metadata -- same
		// always-reserved-slot approach as .checkForUpdates just above, so the
		// icon doesn't jump around the bar as jumps are pushed/popped.
		if AppDefaults.shared.isToolbarFunctionEnabled(.scrollBack, on: .top) || AppDefaults.shared.isToolbarFunctionEnabled(.scrollBack, on: .bottom) {
			let available = currentWebViewController?.isScrollBackAvailable ?? false
			allBarButtonItemInstances(for: .scrollBack).forEach { $0.isEnabled = available }
		}

		updateIgnoreItems()
		updateHideAuthorStyleItems()
		updateTextReplacementItems()
		allBarButtonItemInstances(for: .workInfo).forEach { $0.isEnabled = true }
		rebuildOverflowMenu(for: .top)
		rebuildOverflowMenu(for: .bottom)
	}

	/// Points the Ignore toolbar item(s) at the current article's actions. The
	/// actions are built from this controller's own `article`, not the page view
	/// controller's, so the menu can't lag behind during a page transition. No
	/// actions (not an AO3 work, or no article) means no menu and a disabled item.
	func updateIgnoreItems() {
		let actions = ArticleIgnoreActions.actions(for: article, presenter: self)
		for item in allBarButtonItemInstances(for: .ignore) {
			item.menu = actions.isEmpty ? nil : UIMenu(title: "", children: actions)
			item.isEnabled = !actions.isEmpty
			item.accLabelText = ToolbarFunction.ignore.title
		}
	}

	func updateHideAuthorStyleItems() {
		let isHidden = AppDefaults.shared.articleThemeOverrides.hideAuthorStyle == true
		let image = UIImage(systemName: isHidden ? "doc.plaintext" : "doc.richtext")
		let label = isHidden
			? NSLocalizedString("Show Creator's Style", comment: "Toolbar button: show AO3 author workskin")
			: NSLocalizedString("Hide Creator's Style", comment: "Toolbar button: hide AO3 author workskin")
		let enabled = article != nil
		for item in allBarButtonItemInstances(for: .hideAuthorStyle) {
			item.image = image
			item.accLabelText = label
			item.isEnabled = enabled
		}
	}

	func updateTextReplacementItems() {
		let isDisabled = article.map { AppDefaults.shared.isTextReplacementDisabled(forBookKey: $0.bookKey) } ?? false
		let image = UIImage(systemName: isDisabled ? "text.badge.xmark" : "text.badge.checkmark")
		let label = isDisabled
			? NSLocalizedString("Enable Text Replacement", comment: "Toolbar button: re-enable text replacement for current work")
			: NSLocalizedString("Disable Text Replacement", comment: "Toolbar button: disable text replacement for current work")
		let enabled = article != nil && AppDefaults.shared.textReplacementApplyAutomatically
		for item in allBarButtonItemInstances(for: .textReplacement) {
			item.image = image
			item.accLabelText = label
			item.isEnabled = enabled
		}
	}

	@objc func readingTimeUsageDidChange(_ note: Notification) { updateReadingTimeItems() }

	func updateReadingTimeItems() {
		let calendar = Calendar.current
		let weekday = calendar.component(.weekday, from: Date())
		let limit = AppDefaults.shared.readingTimeDailyLimitMinutes(for: weekday) * 60
		let remaining = max(0, (limit - AppDefaults.shared.readingTimeMinutesUsedTodaySeconds) / 60)
		allBarButtonItemInstances(for: .readingTimeRemaining).forEach {
			$0.title = "\(remaining)m"
			$0.accessibilityLabel = "Reading Time remaining: \(remaining) minutes"
		}
	}

	func displayOrder(for bar: ToolbarBar) -> [ToolbarFunction] {
		AppDefaults.shared.toolbarFunctionOrder(for: bar)
	}

	/// The live UIBarButtonItem(s) this function contributes when placed
	/// inline on `bar` -- .prevNext contributes two items ([next, prev]
	/// on top, matching rightBarButtonItems()'s pre-unification literal
	/// order; [prev, next] on bottom, matching bottomToolbarItems()'s
	/// left-to-right reading-order convention for that bar), every other
	/// function contributes exactly one. Each (function, bar) pair now
	/// has its own instance (see barButtonItemInstances(for:on:) and the
	/// "Cross-bar duplicate support" section above the @lazy
	/// declarations) so placing the same function on both bars at once
	/// -- which AppDefaults.isToolbarFunctionEnabled(_:on:) already
	/// allows -- renders correctly on both, rather than one bar silently
	/// losing the item to whichever bar built last.
	func items(for function: ToolbarFunction, on bar: ToolbarBar) -> [UIBarButtonItem] {
		barButtonItemInstances(for: function, on: bar)
	}

	func flexibleSpaceBarButtonItem() -> UIBarButtonItem {
		UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
	}

	/// Builds `bar`'s inline item array: every ToolbarFunction enabled
	/// inline on `bar` (isToolbarFunctionEnabled(_:on:bar), i.e. not in
	/// that bar's overflow), in displayOrder(for:) order. .top renders
	/// with no separators (matches rightBarButtonItems()'s
	/// pre-unification shape); .bottom inserts flexibleSpace only
	/// between two consecutive present items (matches
	/// bottomToolbarItems()'s pre-unification shape) so any combination,
	/// including none, still renders correctly on either bar.
	func toolbarItems(for bar: ToolbarBar) -> [UIBarButtonItem] {
		let defaults = AppDefaults.shared
		var items: [UIBarButtonItem] = []
		for function in displayOrder(for: bar) where defaults.isToolbarFunctionEnabled(function, on: bar) {
			if bar == .bottom, !items.isEmpty {
				items.append(flexibleSpaceBarButtonItem())
			}
			items.append(contentsOf: self.items(for: function, on: bar))
		}
		return items
	}

	/// Builds `bar`'s full displayed item set: its inline items
	/// (toolbarItems(for:)) plus, when that bar's overflow switch is on
	/// and at least one function is overflow-flagged there, a trailing
	/// overflow icon -- separated by the same flexibleSpace convention
	/// as the inline items themselves, so the bar never starts/ends with
	/// dead space and the overflow icon reads as one more item in the
	/// row rather than a mode switch. Additive on both bars: the
	/// overflow icon sits alongside whatever's inline, it never replaces
	/// it. (Previously the top bar collapsed entirely to a single
	/// overflow icon when its switch was on, discarding its inline
	/// items -- that all-or-nothing behavior diverged from the bottom
	/// bar's already-additive one and from the settings screen's
	/// mockup/cap model, which counts the overflow icon as one slot
	/// alongside inline functions rather than a full-bar mode switch.)
	func toolbarItems(for bar: ToolbarBar, overflowItem: UIBarButtonItem) -> [UIBarButtonItem] {
		let defaults = AppDefaults.shared
		var items = toolbarItems(for: bar)

		if defaults.isToolbarOverflowMenuEnabled(on: bar) {
			rebuildOverflowMenu(for: bar)
			if overflowItem.menu != nil {
				switch bar {
				case .top:
					// rightBarButtonItems renders index 0 closest to the
					// trailing screen edge -- inserting at the front, not
					// appending, is what puts the overflow button at the
					// true rightmost position on this bar.
					items.insert(overflowItem, at: 0)
				case .bottom:
					if !items.isEmpty {
						items.append(flexibleSpaceBarButtonItem())
					}
					items.append(overflowItem)
				}
			}
		}

		return items
	}

	func bottomToolbarItems() -> [UIBarButtonItem] {
		toolbarItems(for: .bottom, overflowItem: bottomOverflowBarButtonItem)
	}

	func rightBarButtonItems() -> [UIBarButtonItem] {
		let defaults = AppDefaults.shared

		if defaults.isToolbarFunctionEnabled(.checkForUpdates, on: .top), let article {
			let eligible = AO3FetchPolicy.canCheckForUpdates(for: article)
			checkForUpdatesBarButtonItem.isEnabled = eligible && AO3FetchPolicy.isNetworkRequestAllowed(for: article)
			// checkForUpdatesBottomBarButtonItem's own isEnabled is kept in
			// sync by updateUI()'s allBarButtonItemInstances(for: .checkForUpdates)
			// sweep, not duplicated here -- this call site only special-cases
			// .top because .top is where checkForUpdates historically lived
			// and where this eligibility re-check on every rightBarButtonItems()
			// build was already happening pre-unification.
		}

		return toolbarItems(for: .top, overflowItem: topOverflowBarButtonItem)
	}

	/// UIAction builder for `function`'s overflow-menu representation --
	/// same title/image/handler pairing rebuildOverflowMenu(for:) used to
	/// build inline per-case before unification, now dispatched
	/// generically. Functions with per-article or session-live state
	/// (.checkForUpdates' eligibility, .prevNext's next/prev
	/// availability, .lock's locked/unlocked title and glyph) keep their
	/// dynamic-state handling here rather than in ToolbarFunction.icon/
	/// title, matching ToolbarFunction's own doc comment on why those
	/// three cases build their own UIAction instead of using the static
	/// icon property.
	func overflowActions(for function: ToolbarFunction) -> [UIAction] {
		switch function {
		case .theme:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.showThemePicker(self as Any)
			}]
		case .tableOfContents:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.showTableOfContents(self as Any)
			}]
		case .find:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.beginFind()
			}]
		case .prevNext:
			let nextTitle = NSLocalizedString("Next Work", comment: "Overflow menu: next article")
			let prevTitle = NSLocalizedString("Previous Work", comment: "Overflow menu: previous article")
			return [
				UIAction(title: nextTitle, image: Assets.Images.nextArticle, attributes: coordinator.isNextArticleAvailable ? [] : .disabled) { [weak self] _ in
					self?.coordinator.selectNextArticle()
				},
				UIAction(title: prevTitle, image: Assets.Images.prevArticle, attributes: coordinator.isPrevArticleAvailable ? [] : .disabled) { [weak self] _ in
					self?.coordinator.selectPrevArticle()
				}
			]
		case .lock:
			let locked = coordinator.isArticleGesturesLocked
			let title = locked
				? NSLocalizedString("Unlock Gestures", comment: "Overflow menu: unlock gestures")
				: NSLocalizedString("Lock Gestures", comment: "Overflow menu: lock gestures")
			return [UIAction(title: title, image: UIImage(systemName: locked ? "lock" : "lock.open")) { [weak self] _ in
				self?.toggleGesturesLocked(self as Any)
			}]
		case .annotations:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.showAnnotationsList(self as Any)
			}]
		case .settings:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.showSettingsFromToolbar(self as Any)
			}]
		case .checkForUpdates:
			guard let article else { return [] }
			let eligible = AO3FetchPolicy.canCheckForUpdates(for: article)
				&& AO3FetchPolicy.isNetworkRequestAllowed(for: article)
			return [UIAction(title: function.title, image: function.icon, attributes: eligible ? [] : .disabled) { [weak self] _ in
				self?.checkForUpdatesFromToolbar(self as Any)
			}]
		case .read:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.toggleRead(self as Any)
			}]
		case .star:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.toggleStar(self as Any)
			}]
		case .heart:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.toggleLoved(self as Any)
			}]
		case .nextUnread:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.coordinator.selectNextUnread()
			}]
		case .action:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.showActivityDialog(self as Any)
			}]
		case .scrollBack:
			let available = currentWebViewController?.isScrollBackAvailable ?? false
			return [UIAction(title: function.title, image: function.icon, attributes: available ? [] : .disabled) { [weak self] _ in
				self?.scrollBack(self as Any)
			}]
		case .scrollToTop:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.scrollToTop(self as Any)
			}]
		case .scrollToBottom:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.scrollToBottom(self as Any)
			}]
		case .readingTimeRemaining:
			return [UIAction(title: function.title, image: function.icon, handler: { (_: UIAction) in })]
		case .readingStats:
			return [UIAction(title: function.title, image: function.icon) { [weak self] _ in
				self?.showReadingStatsFromToolbar(self as Any)
			}]
		case .ignore:
			// Empty (nothing added to the menu) unless the open article is a
			// single AO3 work; same rule as the reader's context menu.
			return ArticleIgnoreActions.actions(for: article, presenter: self)
		case .workInfo:
			let enabled = article != nil
			return [UIAction(title: function.title, image: function.icon, attributes: enabled ? [] : .disabled) { [weak self] _ in
				self?.showWorkInfo(self as Any)
			}]
		case .hideAuthorStyle:
			let isHidden = AppDefaults.shared.articleThemeOverrides.hideAuthorStyle == true
			let title = isHidden
				? NSLocalizedString("Show Creator's Style", comment: "Overflow menu: show AO3 author workskin")
				: NSLocalizedString("Hide Creator's Style", comment: "Overflow menu: hide AO3 author workskin")
			let image = UIImage(systemName: isHidden ? "doc.plaintext" : "doc.richtext")
			let enabled = article != nil
			return [UIAction(title: title, image: image, attributes: enabled ? [] : .disabled) { [weak self] _ in
				self?.toggleHideAuthorStyle(self as Any)
			}]
		case .textReplacement:
			let isDisabled = article.map { AppDefaults.shared.isTextReplacementDisabled(forBookKey: $0.bookKey) } ?? false
			let title = isDisabled
				? NSLocalizedString("Enable Text Replacement", comment: "Overflow menu: re-enable text replacement for current work")
				: NSLocalizedString("Disable Text Replacement", comment: "Overflow menu: disable text replacement for current work")
			let image = UIImage(systemName: isDisabled ? "text.badge.xmark" : "text.badge.checkmark")
			let enabled = article != nil && AppDefaults.shared.textReplacementApplyAutomatically
			return [UIAction(title: title, image: image, attributes: enabled ? [] : .disabled) { [weak self] _ in
				self?.toggleTextReplacementForCurrentWork(self as Any)
			}]
		}
	}

	/// Rebuilds `bar`'s overflow item's menu from that bar's currently
	/// overflow-flagged ToolbarFunctions plus live per-article/session
	/// state -- mirrors toolbarItems(for:)'s own displayOrder(for:) so
	/// both modes present functions in the same order. Called from
	/// rightBarButtonItems() for .top and bottomToolbarItems() for
	/// .bottom (both of which run on every viewDidLoad/updateUI/
	/// toggleGesturesLocked rebuild, since those are the only paths
	/// that reassign navigationItem.rightBarButtonItems/toolbarItems).
	/// No-op (menu cleared, not left stale) when that bar's overflow
	/// mode is off.
	func rebuildOverflowMenu(for bar: ToolbarBar) {
		let defaults = AppDefaults.shared
		let overflowItem = bar == .top ? topOverflowBarButtonItem : bottomOverflowBarButtonItem
		guard defaults.isToolbarOverflowMenuEnabled(on: bar) else {
			overflowItem.menu = nil
			return
		}

		var actions: [UIAction] = []
		for function in displayOrder(for: bar) where defaults.isToolbarFunctionInOverflow(function, on: bar) {
			actions.append(contentsOf: overflowActions(for: function))
		}

		overflowItem.menu = actions.isEmpty ? nil : UIMenu(title: "", children: actions)
	}

	func applyToolbarStyle() {
		applyResolvedArticleBackground()
		applySurfacePaletteNavigationBarAppearance()
		applyBottomToolbarStyle()
	}

	/// Bottom UIToolbar equivalent of SurfacePaletteNavigationBarAware's nav
	/// bar handling. No prior appearance customization existed for this
	/// toolbar at all (it only ever set toolbarItems, the buttons) -- confirmed
	/// by grep, zero UIToolbarAppearance/standardAppearance/isTranslucent
	/// references anywhere in the tree before this. UIToolbar has no
	/// standard/scroll-edge split the way UINavigationBar does, so there's
	/// only one appearance slot pair (standardAppearance/compactAppearance)
	/// to set, not three.
	func applyBottomToolbarStyle() {
		guard let toolbar = navigationController?.toolbar else { return }

		// Styles whatever bottomToolbarItems() actually returned, not a
		// hardcoded native-bottom-function list -- the previous hardcoded
		// array [readBarButtonItem, starBarButtonItem, heartBarButtonItem,
		// nextUnreadBarButtonItem, actionBarButtonItem] silently missed any
		// non-native function placed on .bottom (e.g. .theme inline on
		// .bottom) and, after cross-bar duplicate support, would have
		// tinted the wrong (.top) instance for any function placed on both
		// bars. flexibleSpace items have no tintColor-relevant appearance,
		// so leaving them in this list is harmless.
		let toolbarButtonItems = bottomToolbarItems()

		// Reader Bar Style applies while UIDesignRequiresCompatibility is enabled in Info.plist.
		// Revisit opaque bar background styling if migrating to native iOS 26 Liquid Glass chrome.
		switch AppDefaults.shared.toolbarStyle {
		case .system:
			// UIToolbar.standardAppearance is non-optional (unlike
			// UINavigationItem.standardAppearance, and unlike this toolbar's
			// own compactAppearance) -- nil cannot be assigned to it, full
			// stop, so there's no way to "clear" it back to an absent value
			// the way the nav bar's own .system reset can for adopters with
			// wantsTransparentScrollEdgeAppearance == true. A fresh,
			// unconfigured UIToolbarAppearance() is standardAppearance's own
			// implicit default value on a toolbar nothing has ever touched
			// (confirmed by grep: zero UIToolbarAppearance/standardAppearance
			// references anywhere in the tree before this feature) -- so
			// assigning a new one back is what reproduces that untouched
			// look, not a workaround for the compiler.
			toolbar.standardAppearance = UIToolbarAppearance()
			toolbar.compactAppearance = nil
			toolbar.tintColor = nil
			toolbarButtonItems.forEach { $0.tintColor = nil }
		case .tinted:
			let backgroundColor = Assets.Colors.navigationBarBackground(for: traitCollection)
			let tintColor = Assets.Colors.navigationBarTint(for: traitCollection)
			applyOpaqueBottomToolbarAppearance(toolbar, buttonItems: toolbarButtonItems, backgroundColor: backgroundColor, tintColor: tintColor)
		case .blend:
			let isDark = traitCollection.userInterfaceStyle == .dark
			let colors = ArticleResolvedColors.current(isDark: isDark)
			applyOpaqueBottomToolbarAppearance(toolbar, buttonItems: toolbarButtonItems, backgroundColor: colors.background, tintColor: colors.text)
		}
	}

	func applyOpaqueBottomToolbarAppearance(_ toolbar: UIToolbar, buttonItems: [UIBarButtonItem], backgroundColor: UIColor, tintColor: UIColor?) {
		let appearance = UIToolbarAppearance()
		appearance.configureWithDefaultBackground()
		appearance.backgroundColor = backgroundColor
		toolbar.standardAppearance = appearance
		toolbar.compactAppearance = appearance
		if let tintColor {
			toolbar.tintColor = tintColor
		}
		// Same reasoning as the nav bar's own per-item tint reassignment in
		// SurfacePaletteNavigationBarAware.applyOpaqueNavigationBarAppearance():
		// a UIBarButtonItem already on screen doesn't reliably repaint just
		// because the toolbar's own .tintColor was reassigned after the fact.
		buttonItems.forEach { $0.tintColor = tintColor }
	}

	// See docs/app-chrome-palette.md.
	// applySurfacePaletteNavigationBarAppearance() now comes
	// from the shared SurfacePaletteNavigationBarAware protocol (see
	// Shared/Extensions/SurfacePaletteNavigationBarAware.swift) so
	// MainTimelineModernViewController/MainFeedCollectionViewController can
	// reuse the exact same nav-bar wiring this screen already had.

}
