//
//  ReaderPreferences.swift
//  Nectar
//

import Foundation

enum PageCounterDisplayMode: String, CaseIterable, Sendable {
	case off
	case percentage
	case pageCount
}

/// When the article web view shows its native vertical scroll indicator.
/// Replaces the old Bool-backed showArticleScrollbar, reusing the same
/// on-disk key name (Key.showArticleScrollbar) for its String rawValue.
enum ArticleScrollbarVisibility: String, CaseIterable, Sendable {
	case off
	case whenNotFullScreen
	case always

	var title: String {
		switch self {
		case .off:
			return NSLocalizedString("Off", comment: "Article scrollbar: off")
		case .whenNotFullScreen:
			return NSLocalizedString("Only Outside Full Screen", comment: "Article scrollbar: only outside full screen")
		case .always:
			return NSLocalizedString("Always", comment: "Article scrollbar: always")
		}
	}
}

/// How a new highlight can be created from a text selection in an
/// article -- a mutually-exclusive picker (unlike ArticleToolbarToggle
/// above), not two independent booleans, since "both on at once" isn't a
/// supported combination. Read fresh (not cached) by
/// WebViewController.initAnnotations() on every navigation, same
/// "reasserted on every dequeue" convention this file already uses for
/// showArticleScrollbar/pinchGestureRecognizer.isEnabled on the pooled
/// PreloadedWebView -- a change here takes effect the next time an
/// article is (re)loaded, not instantly for whatever's on screen.
enum AnnotationCreationMethod: String, CaseIterable, Sendable {
	/// HighlightColorPopover: a small floating color-swatch popup shown
	/// near the selection.
	case popup
	/// A "Highlight" item injected into WKWebView's own native
	/// text-selection menu -- see PreloadedWebView.buildMenu(with:).
	case nativeMenu
	/// Neither -- selecting text does nothing. Existing highlights
	/// remain fully viewable/editable via the annotations list and by
	/// tapping an existing <mark>.
	case off
}
