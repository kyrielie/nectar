// annotations.js
//
// Highlight + note anchoring for persisted annotations. Cross-platform
// (iOS and macOS both drive this via the message-handler bridge), which is
// why this is its own file rather than folded into main.js (shared) or
// main_ios.js (iOS-only).
//
// A highlight is anchored to text in a DOM that won't necessarily be
// byte-identical the next time it's rendered (re-extraction, an upstream
// edit), so a stored character offset alone can't be trusted forever. This
// file resolves each annotation's stored selector -- an exact quote plus a
// short prefix/suffix of surrounding text, and a character-offset position
// as a fast path -- against the current document on every render: try the
// stored offset first (cheap, usually still correct); if the text there no
// longer matches the stored quote, fall back to searching for the quote,
// using prefix/suffix to disambiguate if it occurs more than once; if it
// can't be found at all, mark it orphaned rather than dropping it or
// guessing at the wrong occurrence.
//
// Rendering wraps the resolved range in
// <mark class="nnw-highlight" data-annotation-id="..."> by splitting text
// nodes at the range's boundaries (Text.splitText), the same TreeWalker +
// splitText idiom applyVersalCaps (main.js) already uses for the drop-cap
// feature. This is deliberate DOM mutation, not an overlay: it survives
// scrolling/reflow for free (it's real DOM), and gives a real tappable
// element to hang a note-icon affordance off of. main_ios.js's Finder uses
// the same "root selector + cumulative text offset via SHOW_TEXT
// TreeWalker" idiom for find-in-page, but its highlightRects/overlay-<div>
// rendering technique is right only for that ephemeral, no-tap-target case
// -- persisted highlights need permanence across reflow and a real,
// taggable DOM node, so that technique isn't reused here.
//
// An edit-only row (hasHighlight == false, an edit applied -- see
// "Storage shape" below) gets the same tappable-node treatment, just
// without the highlight color: <span class="nnw-edit-only"
// data-annotation-id="..."> instead of <mark class="nnw-highlight">.
// Without this, correcting a highlight's text and then turning "keep
// highlight" off leaves the corrected text as a bare Text node -- nothing
// for handleAnnotationTap/scrollToAnnotation below to find, so the person
// has no way to tap back into that row from the article itself once the
// highlight is gone (only via the annotations list). See
// annotationWrapperSelector, which every lookup by annotationID below
// goes through so it matches either wrapper kind.
//
// Scope of this file: the anchor-resolution and DOM-wrapping algorithm,
// the render/add/remove/update entry points Swift calls via
// evaluateJavaScript, and selection capture -- listening for
// selectionchange and posting textWasSelected so the native side can show
// a color-picker popover, plus computeSelectorForCurrentSelection, called
// once a color is chosen, which turns the live selection into the same
// quote/prefix/suffix/offset selector shape resolveAnnotation expects and
// draws the highlight immediately. The Swift-side message handlers that
// receive textWasSelected/annotationWasTapped, and the popover/note-editor
// UI itself, live in WebViewController and the SwiftUI views next to it.
//
// This file also applies the text-replacement/local-edit layer (see
// docs/annotations.md, "Storage shape"): an annotation row with
// originalText/replacementText set is resolved the same way any other
// annotation's span is, then applyTextEdit swaps that span's DOM content
// for replacementText instead of (or in addition to, if hasHighlight is
// also true) wrapping it in <mark>. resolveDOMRange is the shared
// offset-to-DOM-node mapper both wrapRange and applyTextEdit use.

(function (global) {
	"use strict";

	var HIGHLIGHT_CLASS = "nnw-highlight";
	// The tappable-but-unhighlighted wrapper an edit-only row (hasHighlight
	// == false, an edit applied) renders as -- see the header comment above
	// and wrapEditOnlyTextNode/annotationWrapperSelector below.
	var EDIT_ONLY_CLASS = "nnw-edit-only";
	var DEFAULT_ROOT_SELECTOR = ".articleBody";

	// Text inside an element carrying this attribute is decoration (today
	// only the chapter divider main.js inserts), not article text. It is
	// excluded from the text index, from range-node collection and from
	// find-in-page, so stored offsets and quotes do not depend on which
	// theme's divider glyph happens to be on screen.
	var ORNAMENT_SELECTOR = "[data-nnw-ornament]";

	function isOrnamentText(node) {
		var parent = node.parentElement;
		return !!(parent && parent.closest(ORNAMENT_SELECTOR));
	}

	var annotationTextFilter = {
		acceptNode: function (node) {
			return isOrnamentText(node) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
		}
	};

	// Below this prefix/suffix similarity score (0-1), a multiple-quote-match
	// is treated as ambiguous and the annotation is orphaned rather than
	// guessing at the wrong occurrence.
	var SIMILARITY_FLOOR = 0.5;

	// quotePrefix/quoteSuffix capture window, in characters, on both sides
	// of the quote. Wide enough that NLTokenizer (Swift side,
	// AnnotationsListView) can usually recover the full surrounding
	// sentence from prefix+quote+suffix, not just a fragment. Used both
	// when a selection is first captured (selectorForRange) and whenever
	// an annotation is reanchored (renderAnnotations) -- the reanchor path
	// always recomputes against this current constant rather than reusing
	// whatever length an existing annotation's stored quotePrefix happens
	// to be, so annotations captured before this was widened still
	// self-heal up to the new window the next time their chapter is
	// rendered, the same way offset drift itself self-heals.
	var CONTEXT_CHARS = 200;

	// Same selector main_ios.js's tocNodes() uses to find navigable
	// chapter/book headings (see that function's own comment for why both
	// classes are matched). Duplicated here rather than imported --
	// annotations.js is cross-platform and deliberately doesn't depend on
	// an iOS-only script having run first (see this file's own
	// toBase64/fromBase64 helpers below for the same reasoning).
	var TOC_HEADING_SELECTOR = "h1, h2.heading, h2.toc-heading";

	// Copy of main_ios.js's isAuthorContentHeading (see its comment for the
	// full rationale; keep the two in sync). Inside an AO3 work's
	// `#workskin`, only the extractor's own chapter headings (an h2 that's a
	// direct child of div.chapter.preface.group) are chapters -- any other
	// h1/h2.heading there is author content, and must not be reported as
	// the annotation's chapterTitle.
	function isAuthorContentHeading(h) {
		if (!h.closest("#workskin")) {
			return false;
		}
		var parent = h.parentElement;
		var isExtractorChapterHeading = h.tagName === "H2"
			&& parent !== null
			&& parent.classList.contains("chapter")
			&& parent.classList.contains("preface")
			&& parent.classList.contains("group");
		return !isExtractorChapterHeading;
	}

	// ---- Text extraction -----------------------------------------------
	//
	// Builds the root's full inner text in a single TreeWalker pass
	// (NodeFilter.SHOW_TEXT), recording each text node's cumulative start
	// offset into that combined string. Returns both the text and a
	// parallel array of {node, start, end} entries so resolved
	// [startOffset, endOffset) pairs can be mapped back to real DOM
	// node/offset pairs in wrapRange below.
	function buildTextIndex(root) {
		var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, annotationTextFilter);
		var text = "";
		var entries = [];
		var node;
		while ((node = walker.nextNode())) {
			var start = text.length;
			var content = node.textContent;
			text += content;
			entries.push({ node: node, start: start, end: start + content.length });
		}
		return { text: text, entries: entries };
	}

	// ---- Chapter heading lookup (chapterTitle derivation) ------------------
	//
	// Finds every TOC_HEADING_SELECTOR match inside `root` (the same root
	// buildTextIndex was just walked against for this annotation) and maps
	// each heading element to its cumulative text offset within that same
	// `entries` table, by locating the first text-index entry contained
	// within the heading element. Deliberately scoped to `root`
	// (annotation.rootSelector, default .articleBody), not `document` --
	// tocNodes() in main_ios.js queries document-wide, which also matches
	// the template's own chrome-level `.articleTitle h1` (the book's own
	// title, rendered outside .articleBody); scoping to root here means
	// that chrome heading is never considered a "chapter" for this
	// purpose, and more importantly keeps heading offsets in the exact
	// same coordinate space as the annotation's own startOffset/endOffset
	// (both measured against the same buildTextIndex(root) call) rather
	// than needing to translate between a document-wide index and a
	// root-scoped one.
	function buildHeadingIndex(root, entries) {
		var headings = Array.from(root.querySelectorAll(TOC_HEADING_SELECTOR)).filter(function (h) { return !isAuthorContentHeading(h); });
		var index = [];
		for (var i = 0; i < headings.length; i++) {
			var heading = headings[i];
			var offset = null;
			for (var j = 0; j < entries.length; j++) {
				if (heading.contains(entries[j].node)) {
					offset = entries[j].start;
					break;
				}
			}
			if (offset !== null) {
				index.push({ offset: offset, title: heading.textContent.trim() });
			}
		}
		return index;
	}

	// The nearest preceding heading's title for a given text offset, or
	// null if there's no heading before it at all (front matter, or an
	// ordinary single-heading book whose one heading lives outside
	// .articleBody and was therefore never indexed -- see
	// buildHeadingIndex). headingIndex is assumed sorted in document
	// order, which querySelectorAll already guarantees.
	function nearestChapterTitle(headingIndex, offset) {
		var best = null;
		for (var i = 0; i < headingIndex.length; i++) {
			if (headingIndex[i].offset <= offset) {
				best = headingIndex[i];
			} else {
				break;
			}
		}
		return best ? best.title : null;
	}

	// ---- Similarity scoring (for disambiguating multiple quote matches) --
	//
	// A simple, dependency-free similarity: proportion of matching
	// characters at corresponding positions from the end of the candidate
	// prefix / start of the candidate suffix, compared against the stored
	// prefix/suffix. This doesn't need to be a general string-distance
	// algorithm -- prefix/suffix strings are short (tens of characters) and
	// only need to rank candidates relative to each other.
	function similarity(a, b) {
		if (!a && !b) return 1;
		if (!a || !b) return 0;
		var len = Math.min(a.length, b.length);
		if (len === 0) return 0;
		var matches = 0;
		for (var i = 0; i < len; i++) {
			if (a[i] === b[i]) matches++;
		}
		return matches / Math.max(a.length, b.length);
	}

	// Score a candidate match's surrounding context against the stored
	// prefix/suffix selector. Prefix is compared right-aligned (characters
	// immediately before the match matter most), suffix left-aligned
	// (characters immediately after matter most).
	function scoreCandidate(text, matchStart, matchEnd, quotePrefix, quoteSuffix) {
		var prefixLen = quotePrefix ? quotePrefix.length : 0;
		var suffixLen = quoteSuffix ? quoteSuffix.length : 0;

		var candidatePrefix = text.slice(Math.max(0, matchStart - prefixLen), matchStart);
		var candidateSuffix = text.slice(matchEnd, matchEnd + suffixLen);

		var prefixScore = similarity(candidatePrefix, quotePrefix || "");
		var suffixScore = similarity(candidateSuffix, quoteSuffix || "");

		// Weight equally; either side matching well is meaningful signal.
		return (prefixScore + suffixScore) / 2;
	}

	// Finds every non-overlapping occurrence of `quote` in `text`.
	function findAllOccurrences(text, quote) {
		var occurrences = [];
		if (!quote) return occurrences;
		var fromIndex = 0;
		while (true) {
			var index = text.indexOf(quote, fromIndex);
			if (index === -1) break;
			occurrences.push({ start: index, end: index + quote.length });
			fromIndex = index + 1; // allow overlapping matches to be considered
		}
		return occurrences;
	}

	// ---- Core resolution --------------------------------------------------
	//
	// Attempts to resolve one annotation's stored selector against the
	// current `text`. Returns:
	//   { status: "unchanged" }                              -- stored offsets still valid
	//   { status: "reanchored", startOffset, endOffset }      -- moved, found unambiguously
	//   { status: "orphaned" }                                -- not found, or ambiguous below the similarity floor
	function resolveAnnotation(annotation, text) {
		var start = annotation.startOffset;
		var end = annotation.endOffset;
		var quoteExact = annotation.quoteExact;

		// Step 2: try the stored position first.
		if (
			typeof start === "number" &&
			typeof end === "number" &&
			start >= 0 &&
			end <= text.length &&
			start < end &&
			text.slice(start, end) === quoteExact
		) {
			return { status: "unchanged" };
		}

		// Step 3: stored position didn't match (or wasn't set/valid) -- fall
		// back to a full quote search, disambiguated by prefix/suffix when
		// there's more than one occurrence.
		var occurrences = findAllOccurrences(text, quoteExact);

		if (occurrences.length === 0) {
			return { status: "orphaned" };
		}

		if (occurrences.length === 1) {
			var only = occurrences[0];
			return { status: "reanchored", startOffset: only.start, endOffset: only.end };
		}

		// Multiple matches: score each by prefix/suffix similarity and take
		// the best above the floor. Below the floor, orphan rather than
		// guess wrong silently.
		var best = null;
		var bestScore = -1;
		for (var i = 0; i < occurrences.length; i++) {
			var occurrence = occurrences[i];
			var score = scoreCandidate(text, occurrence.start, occurrence.end, annotation.quotePrefix, annotation.quoteSuffix);
			if (score > bestScore) {
				bestScore = score;
				best = occurrence;
			}
		}

		if (best && bestScore >= SIMILARITY_FLOOR) {
			return { status: "reanchored", startOffset: best.start, endOffset: best.end };
		}

		return { status: "orphaned" };
	}

	// ---- DOM mapping + wrapping --------------------------------------------
	//
	// Maps a resolved [startOffset, endOffset) pair in the combined-text
	// coordinate space back to a Range against real DOM nodes, using the
	// same `entries` table buildTextIndex produced, then splits text nodes
	// at both boundaries (Text.splitText, applyVersalCaps' technique) and
	// wraps every text node fully contained within the range in a <mark>.
	// A range spanning multiple text nodes (crosses an inline element or
	// paragraph boundary) wraps each contained text node individually with
	// the same data-annotation-id, rather than collapsing to textContent --
	// same "don't discard inline markup" requirement applyVersalCaps'
	// header comment already states.
	// Maps a resolved [startOffset, endOffset) pair in the combined-text
	// coordinate space back to a real DOM Range, using the same `entries`
	// table buildTextIndex produced, splitting text nodes at both
	// boundaries (Text.splitText, applyVersalCaps' technique) so the range's
	// start/end containers land exactly on a text-node boundary. Extracted
	// out of wrapRange so applyTextEdit below can share it rather than
	// duplicating the boundary math -- one offset-to-DOM mapper serving
	// both highlighting and text-editing.
	//
	// Trims the trailing boundary first (higher offset) so the earlier
	// splitText call for the leading boundary doesn't invalidate an
	// already-computed trailing offset within the same entry.
	function resolveDOMRange(entries, startOffset, endOffset) {
		var startContainer = null;
		var startLocalOffset = 0;
		var endContainer = null;
		var endLocalOffset = 0;

		for (var i = 0; i < entries.length; i++) {
			var entry = entries[i];

			// Entry lies entirely outside the range.
			if (entry.end <= startOffset || entry.start >= endOffset) continue;

			var node = entry.node;
			var nodeStart = entry.start;

			// Trim the trailing portion first (higher offset), so the earlier
			// splitText call below doesn't invalidate this one's offset.
			var localEnd = Math.min(endOffset, entry.end) - nodeStart;
			var tailNode = null;
			if (localEnd < node.textContent.length) {
				tailNode = node.splitText(localEnd);
			}

			// Trim the leading portion, if this entry starts before the range.
			var localStart = Math.max(startOffset, entry.start) - nodeStart;
			var middleNode = node;
			if (localStart > 0) {
				middleNode = node.splitText(localStart);
			}

			if (startContainer === null) {
				startContainer = middleNode;
				startLocalOffset = 0;
			}
			// endOffset is exclusive -- the last entry actually touched by
			// the range ends at middleNode's own length (its full trimmed
			// content, since any trailing remainder was already split off
			// into tailNode above).
			endContainer = middleNode;
			endLocalOffset = middleNode.textContent.length;
		}

		if (startContainer === null || endContainer === null) {
			return null;
		}

		var range = document.createRange();
		range.setStart(startContainer, startLocalOffset);
		range.setEnd(endContainer, endLocalOffset);
		return range;
	}

	// Wraps every text node fully contained within [startOffset, endOffset)
	// in a <mark>, via resolveDOMRange for the boundary-splitting work. A
	// range spanning multiple text nodes (crosses an inline element or
	// paragraph boundary) wraps each contained text node individually with
	// the same data-annotation-id, rather than collapsing to textContent --
	// same "don't discard inline markup" requirement applyVersalCaps'
	// header comment already states.
	function wrapRange(entries, startOffset, endOffset, annotationID, colorName) {
		var range = resolveDOMRange(entries, startOffset, endOffset);
		if (!range) return [];
		return wrapDOMRange(range, annotationID, colorName);
	}

	// Collects every Text node fully contained within an already-resolved
	// Range -- the shared node-finding step both wrapDOMRange (highlight)
	// and wrapEditOnlyDOMRange (edit-only) build their wrapping loop on top
	// of, so there's exactly one implementation of "which text nodes does
	// this range touch," not two.
	//
	// range.commonAncestorContainer is itself a Text node (not an
	// element) whenever the whole range sits inside a single text node --
	// the common case for a short highlight/edit that doesn't cross an
	// inline element or paragraph boundary. A TreeWalker only ever visits
	// descendants of its root, never the root itself, so rooting the
	// walker directly at commonAncestorContainer in that case would visit
	// nothing (a Text node has no children) and silently find zero nodes.
	// Handled as its own fast path below, checked before the general
	// multi-node TreeWalker case.
	function collectRangeTextNodes(range) {
		// nodeType 3 is TEXT_NODE (DOM Node.TEXT_NODE) -- used as a raw
		// numeric constant rather than referencing the global Node object,
		// since this file's other environment-provided globals (NodeFilter,
		// CSS) are passed in explicitly by the caller rather than assumed
		// ambient, and Node itself has never been one of them.
		if (range.commonAncestorContainer.nodeType === 3) {
			return isOrnamentText(range.commonAncestorContainer) ? [] : [range.commonAncestorContainer];
		}

		var nodes = [];
		var walker = document.createTreeWalker(range.commonAncestorContainer, NodeFilter.SHOW_TEXT, annotationTextFilter);
		var node;
		while ((node = walker.nextNode())) {
			if (range.intersectsNode(node)) {
				nodes.push(node);
			}
		}
		return nodes;
	}

	// Wraps every text node fully contained within an already-resolved
	// Range in a <mark> -- the shared tail end of wrapRange (called with
	// fresh offsets) and applyTextEdit's own composed-rendering case
	// (called with the exact Range applyTextEdit already produced, not
	// re-resolved against post-edit offsets -- see applyTextEdit's own
	// comment).
	function wrapDOMRange(range, annotationID, colorName, isTextEdit) {
		return collectRangeTextNodes(range).map(function (node) {
			return wrapTextNode(node, annotationID, colorName, isTextEdit);
		});
	}

	// The edit-only counterpart to wrapDOMRange, for a row with
	// hasHighlight == false: same node-finding, but wraps in the plain,
	// unhighlighted <span class="nnw-edit-only"> instead of <mark
	// class="nnw-highlight"> -- see the header comment's "An edit-only
	// row" paragraph for why this still needs a real wrapper at all.
	function wrapEditOnlyDOMRange(range, annotationID) {
		return collectRangeTextNodes(range).map(function (node) {
			return wrapEditOnlyTextNode(node, annotationID);
		});
	}

	// Wraps a single Text node (already isolated to exactly the desired
	// span by resolveDOMRange's splitText calls) in a <mark>. Shared by
	// both of wrapDOMRange's callers via collectRangeTextNodes above, so
	// there's exactly one implementation of "build and insert the <mark>
	// element," not two.
	function wrapTextNode(textNode, annotationID, colorName, isTextEdit) {
		var mark = document.createElement("mark");
		mark.className = HIGHLIGHT_CLASS;
		mark.setAttribute("data-annotation-id", annotationID);
		if (colorName) {
			mark.setAttribute("data-annotation-color", colorName);
		}
		if (isTextEdit) {
			mark.setAttribute("data-text-edit", "1");
		}
		textNode.parentNode.insertBefore(mark, textNode);
		mark.appendChild(textNode);
		return mark;
	}

	// wrapTextNode's edit-only counterpart: a <span class="nnw-edit-only">
	// with no color attribute at all -- an edit-only row has no highlight
	// color to carry, and core.css's nnw-edit-only rule deliberately
	// doesn't paint one, so there's nothing for a color attribute to
	// drive here.
	function wrapEditOnlyTextNode(textNode, annotationID) {
		var span = document.createElement("span");
		span.className = EDIT_ONLY_CLASS;
		span.setAttribute("data-annotation-id", annotationID);
		span.setAttribute("data-text-edit", "1");
		textNode.parentNode.insertBefore(span, textNode);
		span.appendChild(textNode);
		return span;
	}

	// Selector matching whichever wrapper kind annotationID actually
	// rendered as -- a highlighted mark.nnw-highlight, or an edit-only
	// span.nnw-edit-only (see wrapEditOnlyTextNode above). Every lookup by
	// annotationID below (unwrapping before a re-render, the tap handler,
	// scrollToAnnotation) has to match both, since which one exists for a
	// given row depends on its current hasHighlight and isn't something
	// any of those call sites already know going in.
	function annotationWrapperSelector(annotationID) {
		var idSelector = '[data-annotation-id="' + cssEscape(annotationID) + '"]';
		return "mark." + HIGHLIGHT_CLASS + idSelector + ", span." + EDIT_ONLY_CLASS + idSelector;
	}

	// ---- Line-height headroom for the highlight-clipping fix -----------
	//
	// core.css's mark.nnw-highlight rule needs to know how much vertical
	// breathing room the surrounding paragraph's line-height actually
	// leaves, so its own padding can stay within that room instead of
	// bleeding into the line above/below (see docs/annotations.md,
	// "Multi-line highlight clipping"). CSS has no way to read an
	// ancestor's computed line-height as a font-size-relative ratio on
	// its own, so this is computed here and handed to core.css as a
	// custom property -- the same "JS/Swift sets a custom property, CSS
	// consumes it" layering WebViewController.applyHighlightPaletteColors()
	// already uses for --nnw-highlight-*.
	//
	// Read from `root` (the same element the caller already resolved
	// annotations against), not `document.body` or a hardcoded selector
	// -- a caller-supplied rootSelector always names the element whose
	// line-height this highlight actually renders under.
	//
	// Every bundled theme's stylesheet.css sets line-height explicitly
	// (see ArticleThemeOverrides.swift's own comment on why it can't be
	// left unset), so getComputedStyle's lineHeight/fontSize are always
	// numeric in practice -- but "normal" or an unparsed value would
	// resolve to NaN, in which case the property is deliberately left
	// unset rather than writing a bad value into the cascade, so
	// core.css's own var() fallback (1.4) applies instead.
	function updateLineHeightProperty(root) {
		var style = global.getComputedStyle(root);
		var lineHeightPx = parseFloat(style.lineHeight);
		var fontSizePx = parseFloat(style.fontSize);
		if (!isFinite(lineHeightPx) || !isFinite(fontSizePx) || fontSizePx <= 0) {
			return;
		}
		document.documentElement.style.setProperty("--nnw-line-height", String(lineHeightPx / fontSizePx));
	}

	// Applies a text replacement over [startOffset, endOffset): resolves
	// the exact DOM range via resolveDOMRange (the same shared boundary
	// math wrapRange uses), deletes its contents, and inserts a new Text
	// node with replacementText in its place. Returns the resulting Range
	// (now collapsed around the freshly-inserted text) so a caller that
	// also needs this same span highlighted (a row with hasHighlight ==
	// true and originalText set -- see "Applying edits" in
	// docs/annotations.md) can wrap it immediately via wrapDOMRange
	// without re-resolving offsets against the post-edit DOM a second
	// time, which would be wrong: the DOM has already changed shape by the
	// time this returns.
	function applyTextEdit(entries, startOffset, endOffset, replacementText) {
		var range = resolveDOMRange(entries, startOffset, endOffset);
		if (!range) return null;

		range.deleteContents();
		var textNode = document.createTextNode(replacementText);
		range.insertNode(textNode);

		var resultRange = document.createRange();
		resultRange.selectNode(textNode);
		return resultRange;
	}

	// Removes any existing wraps for annotationID -- <mark class=
	// "nnw-highlight"> or <span class="nnw-edit-only"> alike, via
	// annotationWrapperSelector -- unwrapping their text content back into
	// the surrounding DOM (used by removeAnnotationHighlight and before
	// re-rendering during re-anchoring, so a moved highlight, or a moved
	// edit-only row, doesn't leave a stale duplicate wrapper behind at its
	// old position).
	function unwrapAnnotation(root, annotationID) {
		var marks = root.querySelectorAll(annotationWrapperSelector(annotationID));
		marks.forEach(function (mark) {
			var parent = mark.parentNode;
			if (!parent) return;
			while (mark.firstChild) {
				parent.insertBefore(mark.firstChild, mark);
			}
			parent.removeChild(mark);
			parent.normalize();
		});
	}

	function cssEscape(value) {
		if (global.CSS && typeof global.CSS.escape === "function") {
			return global.CSS.escape(value);
		}
		// Minimal fallback for environments without CSS.escape (older
		// WebKit, or the headless test environment) -- annotationIDs are
		// client-generated UUIDs, so this only needs to be safe for that
		// character set, not general-purpose.
		return String(value).replace(/[^a-zA-Z0-9_-]/g, "\\$&");
	}

	// ---- Public entry points ------------------------------------------------

	// Resolves and draws every annotation's highlight against the current
	// document. Called after DOMContentLoaded with the full set for this
	// article. Returns a single reanchor report ({ moved: [...], orphanedIDs: [...] })
	// rather than posting per-annotation, to keep the bridge chatty-message
	// count bounded on chapters with many highlights -- the actual postMessage
	// call is Swift-bridge wiring (later step); this function just computes
	// and returns the report so that call site can send it.
	//
	// A row with originalText set (see docs/annotations.md's "Storage
	// shape") is a text replacement, not just a highlight: its span is
	// resolved against the *original* (pre-edit) text the same way any
	// other annotation's span is (the offset-shift pipeline that writes
	// edit rows keeps every row's stored offsets in the same
	// original-stored-text coordinate space -- see "Applying edits"), then
	// applyTextEdit swaps that span's DOM content for replacementText
	// before this annotation (or the next one in document order) is
	// resolved -- so edits are applied in descending offset order within
	// this same forEach pass: the annotations array is expected sorted
	// descending by startOffset by the caller (WebViewController), for the
	// exact reason described in "Applying edits" -- processing
	// right-to-left means an earlier edit's stored offset is never
	// invalidated by a later edit shifting the text underneath it. The
	// same returned Range is then wrapped immediately after the edit, not
	// re-resolved against the post-edit DOM a second time -- in <mark> if
	// hasHighlight is also true, or in the plain, unhighlighted
	// <span class="nnw-edit-only"> otherwise (see wrapEditOnlyDOMRange),
	// so an edit whose highlight has been turned off still has a real
	// node to tap back into.
	function renderAnnotations(annotations, options) {
		options = options || {};
		var rootSelector = options.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector);

		var report = { moved: [], orphanedIDs: [] };
		if (!root || !annotations || !annotations.length) {
			return report;
		}
		updateLineHeightProperty(root);

		revertEphemeralReplacements(root);

		annotations.forEach(function (annotation) {
			unwrapAnnotation(root, annotation.annotationID);
		});

		var sortedAnnotations = annotations.slice().sort(function (a, b) {
			return (b.startOffset || 0) - (a.startOffset || 0);
		});

		var renderedHighlights = [];
		var cachedRoot = null;
		var cachedIndex = null;
		sortedAnnotations.forEach(function (annotation) {
			var effectiveRoot = document.querySelector(annotation.rootSelector || rootSelector) || root;
			if (!cachedIndex || effectiveRoot !== cachedRoot) {
				cachedRoot = effectiveRoot;
				cachedIndex = buildTextIndex(effectiveRoot);
			}
			var index = cachedIndex;
			var resolution = resolveAnnotation(annotation, index.text);

			if (resolution.status === "orphaned") {
				report.orphanedIDs.push(annotation.annotationID);
				return;
			}

			var startOffset = resolution.status === "reanchored" ? resolution.startOffset : annotation.startOffset;
			var endOffset = resolution.status === "reanchored" ? resolution.endOffset : annotation.endOffset;

			// Wrapping splits text nodes, which leaves the cached entry for
			// a node that an earlier (higher-offset) highlight already
			// wrapped pointing at only its first half. A range that
			// overlaps one of those would then be clipped, so re-walk the
			// DOM first. Wraps never change text, so offsets stay valid;
			// non-overlapping annotations keep using the cached index, and
			// edits are not re-indexed here because they change text length
			// and rely on the descending-offset order instead.
			var overlapsRendered = renderedHighlights.some(function (r) {
				return startOffset < r.end && endOffset > r.start;
			});
			if (overlapsRendered) {
				cachedIndex = buildTextIndex(effectiveRoot);
				index = cachedIndex;
			}

			if (annotation.originalText != null && annotation.replacementText != null) {
				var editRange = applyTextEdit(index.entries, startOffset, endOffset, annotation.replacementText);
				if (editRange) {
					if (annotation.hasHighlight) {
						wrapDOMRange(editRange, annotation.annotationID, annotation.color, true);
						renderedHighlights.push({ id: annotation.annotationID, start: startOffset, end: endOffset });
					} else {
						// No highlight color to draw, but still needs a
						// real, tappable node -- see wrapEditOnlyDOMRange
						// and the header comment's "An edit-only row"
						// paragraph.
						wrapEditOnlyDOMRange(editRange, annotation.annotationID);
					}
				}
			} else {
				wrapRange(index.entries, startOffset, endOffset, annotation.annotationID, annotation.color);
				renderedHighlights.push({ id: annotation.annotationID, start: startOffset, end: endOffset });
			}

			if (resolution.status === "reanchored") {
				var resolvedText = index.text.slice(startOffset, endOffset);
				var headingIndex = buildHeadingIndex(effectiveRoot, index.entries);
				report.moved.push({
					annotationID: annotation.annotationID,
					startOffset: startOffset,
					endOffset: endOffset,
					quoteExact: resolvedText,
					quotePrefix: index.text.slice(Math.max(0, startOffset - CONTEXT_CHARS), startOffset),
					quoteSuffix: index.text.slice(endOffset, endOffset + CONTEXT_CHARS),
					chapterTitle: nearestChapterTitle(headingIndex, startOffset)
				});
			}
		});

		applyOverlapUnderlines(root);

		return report;
	}

	// Longest-first overlap detection (matches Ambrosia's HighlightBridge):
	// inner/shorter overlapping highlights render as a 2px colored underline
	// instead of masking the outer highlight's background fill. Computed from
	// the live DOM so both initial renderAnnotations and live highlight
	// creation/removal stay consistent without waiting for a reload.
	function applyOverlapUnderlines(root) {
		if (!root) return;
		var allMarks = root.querySelectorAll("mark." + HIGHLIGHT_CLASS);
		for (var i = 0; i < allMarks.length; i++) {
			allMarks[i].removeAttribute("data-overlap");
		}
		if (!allMarks.length) return;

		var index = buildTextIndex(root);
		var spansByID = Object.create(null);
		for (var ei = 0; ei < index.entries.length; ei++) {
			var entry = index.entries[ei];
			var el = entry.node.parentElement;
			while (el && el !== root) {
				if (el.tagName && el.tagName.toLowerCase() === "mark" && el.classList && el.classList.contains(HIGHLIGHT_CLASS)) {
					var id = el.getAttribute("data-annotation-id");
					if (id) {
						var existing = spansByID[id];
						if (!existing) {
							spansByID[id] = { id: id, start: entry.start, end: entry.end };
						} else {
							if (entry.start < existing.start) existing.start = entry.start;
							if (entry.end > existing.end) existing.end = entry.end;
						}
					}
				}
				el = el.parentElement;
			}
		}

		var renderedHighlights = Object.keys(spansByID).map(function (id) {
			return spansByID[id];
		});
		renderedHighlights.sort(function (a, b) {
			return (b.end - b.start) - (a.end - a.start);
		});

		var placedRanges = [];
		renderedHighlights.forEach(function (item) {
			var overlaps = placedRanges.some(function (r) {
				return item.start < r.end && item.end > r.start;
			});
			if (overlaps) {
				var marks = root.querySelectorAll('mark.' + HIGHLIGHT_CLASS + '[data-annotation-id="' + cssEscape(item.id) + '"]');
				for (var mi = 0; mi < marks.length; mi++) {
					marks[mi].setAttribute("data-overlap", "underline");
				}
			}
			placedRanges.push(item);
		});
	}

	// Draws a single new highlight immediately (the "no round trip needed
	// before the person sees it highlighted" path). Unlike
	// renderAnnotations, this trusts the passed-in offsets as-is --
	// they were just computed against the live selection, not stored data
	// that might be stale.
	function addAnnotationHighlight(annotation, options) {
		options = options || {};
		var rootSelector = annotation.rootSelector || options.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector);
		if (!root) return [];

		updateLineHeightProperty(root);
		var index = buildTextIndex(root);
		var marks = wrapRange(index.entries, annotation.startOffset, annotation.endOffset, annotation.annotationID, annotation.color);
		applyOverlapUnderlines(root);
		return marks;
	}

	function removeAnnotationHighlight(annotationID, options) {
		options = options || {};
		var rootSelector = options.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector) || document;
		unwrapAnnotation(root, annotationID);
		if (root !== document) {
			applyOverlapUnderlines(root);
		}
	}

	// Deleting a row that also carries a text edit (hasHighlight and/or
	// originalText/replacementText set -- see docs/annotations.md,
	// "Storage shape") needs to put the original text back, not just
	// unwrap whatever's currently in the DOM. removeAnnotationHighlight's
	// unwrapAnnotation call keeps the wrapper's *current* text content,
	// which is correct for a highlight-only row (the DOM text was never
	// touched) but wrong here: applyTextEdit already mutated the DOM to
	// replacementText at render time, so unwrapping alone leaves the
	// replacement text stuck in the document forever, even though the
	// annotation row itself is gone.
	//
	// Finds the wrapper the same way unwrapAnnotation does (via
	// annotationWrapperSelector), replaces its text content with
	// originalText, then unwraps it -- same end state a highlight-only
	// delete leaves, just arrived at via a text swap first. A wrapper with
	// more than one child node (shouldn't normally happen for either the
	// mark.nnw-highlight or span.nnw-edit-only shapes this file creates,
	// both of which wrap a single Text node) is collapsed to one Text node
	// containing originalText, rather than only touching firstChild and
	// risking leftover sibling nodes after the swap.
	// encodedArgs is base64(JSON({annotationID, originalText, rootSelector?})) --
	// originalText is arbitrary article text (quotes, newlines, etc.), so
	// this follows the same encoded-args convention
	// addHighlightFromSelection/computeTextEditPlanEncoded use, rather
	// than taking originalText as a raw parameter a caller would have to
	// interpolate directly into the JS call string.
	function revertTextEdit(encodedArgs) {
		var args;
		try {
			args = JSON.parse(fromBase64(encodedArgs));
		} catch (e) {
			return;
		}
		var rootSelector = args.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector) || document;
		var wrappers = root.querySelectorAll(annotationWrapperSelector(args.annotationID));
		wrappers.forEach(function (wrapper) {
			while (wrapper.firstChild) {
				wrapper.removeChild(wrapper.firstChild);
			}
			wrapper.appendChild(document.createTextNode(args.originalText));
		});
		unwrapAnnotation(root, args.annotationID);
	}

	// ---- Base64 helpers (for the evaluateJavaScript call/response convention) --
	//
	// Self-contained rather than reused from main_ios.js's toBase64, since
	// this file is cross-platform and can't assume an iOS-only script ran
	// first (or at all, on macOS). Plain btoa()/atob() only handle Latin-1
	// (code points 0-255) and throw on anything outside that range, which
	// real article/quote text hits constantly -- curly quotes, em dashes,
	// accented characters, emoji -- so both directions go through the
	// encodeURIComponent/decodeURIComponent round trip below.
	function toBase64(str) {
		return global.btoa(unescape(encodeURIComponent(str)));
	}

	function fromBase64(str) {
		return decodeURIComponent(escape(global.atob(str)));
	}

	function updateAnnotationColor(annotationID, colorName, options) {
		options = options || {};
		var rootSelector = options.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector) || document;
		var marks = root.querySelectorAll('mark.' + HIGHLIGHT_CLASS + '[data-annotation-id="' + cssEscape(annotationID) + '"]');
		marks.forEach(function (mark) {
			mark.setAttribute("data-annotation-color", colorName);
		});
	}

	// Scrolls the first wrapper for annotationID into view and adds a
	// brief flash class (nnw-highlight-flash, styled in core.css) so the
	// destination is obvious even against a highlight color the person
	// might not immediately spot on a long page -- same "land in a
	// specific spot, not just the general area" goal scrollToHeading
	// serves for table-of-contents navigation, but keyed on an annotation
	// ID against a real DOM node rather than a heading index. A range
	// spanning multiple text nodes produces multiple wrapper elements (see
	// wrapRange/wrapEditOnlyDOMRange); scrolling to the first is
	// sufficient since they're always visually contiguous. Matches either
	// wrapper kind via annotationWrapperSelector, so navigating here from
	// the annotations list still lands correctly on an edit-only row
	// (hasHighlight == false) -- core.css's nnw-edit-only rule includes
	// the same flash animation so this is still visible even with no
	// highlight color to land against.
	function scrollToAnnotation(annotationID, options) {
		options = options || {};
		var rootSelector = options.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector) || document;
		var target = root.querySelector(annotationWrapperSelector(annotationID));
		if (!target) return false;

		target.scrollIntoView({ block: "center" });
		target.classList.add("nnw-highlight-flash");
		setTimeout(function () {
			target.classList.remove("nnw-highlight-flash");
		}, 1500);
		return true;
	}

	// ---- Selection capture ----------------------------------------------
	//
	// Turns a live Range (the person's current selection, or a
	// programmatically constructed one) into the same
	// {quoteExact, quotePrefix, quoteSuffix, startOffset, endOffset,
	// rootSelector} selector shape stored annotations use, by locating the
	// range's boundaries within the same cumulative text index
	// buildTextIndex produces elsewhere in this file. This is the
	// selection-time counterpart to resolveAnnotation's render-time lookup
	// -- same coordinate space, opposite direction.
	function buildCanonicalTextIndex(root) {
		var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, annotationTextFilter);
		var text = "";
		var entries = [];
		var node;
		while ((node = walker.nextNode())) {
			var start = text.length;
			var displayContent = node.textContent || "";
			var parent = node.parentElement;
			var canonicalContent = displayContent;
			var isEphemeral = false;
			if (parent && parent.getAttribute && parent.getAttribute("data-ephemeral-replacement") === "1") {
				var orig = parent.getAttribute("data-original-text");
				if (typeof orig === "string") {
					canonicalContent = orig;
					isEphemeral = true;
				}
			}
			text += canonicalContent;
			entries.push({
				node: node,
				start: start,
				end: start + canonicalContent.length,
				displayLength: displayContent.length,
				canonicalLength: canonicalContent.length,
				isEphemeral: isEphemeral
			});
		}
		return { text: text, entries: entries };
	}

	function mapLocalOffsetToCanonical(entry, localOffset, isEnd) {
		if (!entry.isEphemeral) {
			return localOffset;
		}
		if (localOffset <= 0) return 0;
		if (localOffset >= entry.displayLength) return entry.canonicalLength;
		// Snap partial selections inside an ephemeral replacement span to
		// whole-span canonical boundaries so highlights never split replaced text.
		return isEnd ? entry.canonicalLength : 0;
	}

	function selectorForRange(range, root, rootSelector) {
		var index = buildCanonicalTextIndex(root);

		var startOffset = null;
		var endOffset = null;

		for (var i = 0; i < index.entries.length; i++) {
			var entry = index.entries[i];
			if (startOffset === null && entry.node === range.startContainer) {
				startOffset = entry.start + mapLocalOffsetToCanonical(entry, range.startOffset, false);
			}
			if (entry.node === range.endContainer) {
				endOffset = entry.start + mapLocalOffsetToCanonical(entry, range.endOffset, true);
			}
		}

		if (startOffset === null || endOffset === null || endOffset <= startOffset) {
			return null;
		}

		var quoteExact = index.text.slice(startOffset, endOffset);
		var headingIndex = buildHeadingIndex(root, index.entries);

		return {
			quoteExact: quoteExact,
			quotePrefix: index.text.slice(Math.max(0, startOffset - CONTEXT_CHARS), startOffset),
			quoteSuffix: index.text.slice(endOffset, Math.min(index.text.length, endOffset + CONTEXT_CHARS)),
			rootSelector: rootSelector,
			startOffset: startOffset,
			endOffset: endOffset,
			chapterTitle: nearestChapterTitle(headingIndex, startOffset)
		};
	}

	// Called via evaluateJavaScript right after the person taps a color
	// swatch: evaluateJavaScript("addHighlightFromSelection(\"<base64 JSON
	// {annotationID, color, rootSelector?}>\")"). Computes the selector
	// against the current selection, draws the highlight immediately so
	// there's no visible delay before the person sees it highlighted,
	// clears the selection, and returns the selector as a base64-encoded
	// JSON string -- the same call/response shape getTableOfContents and
	// updateFind already use -- so the native side can persist it. Returns
	// the base64 encoding of the literal string "null" if there's no
	// usable selection (e.g. the person dismissed the popover without a
	// selection surviving), which the Swift side decodes and checks for
	// same as any other JSON null.
	function addHighlightFromSelection(encodedArgs) {
		var args;
		try {
			args = JSON.parse(fromBase64(encodedArgs));
		} catch (e) {
			return toBase64("null");
		}

		var rootSelector = args.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector);
		var selection = global.getSelection ? global.getSelection() : null;

		if (!root || !selection || selection.rangeCount === 0 || selection.isCollapsed) {
			return toBase64("null");
		}

		var range = selection.getRangeAt(0);
		if (!root.contains(range.commonAncestorContainer)) {
			return toBase64("null");
		}

		var selector = selectorForRange(range, root, rootSelector);
		if (!selector) {
			return toBase64("null");
		}

		var liveIndex = buildTextIndex(root);
		var liveStart = null;
		var liveEnd = null;
		for (var k = 0; k < liveIndex.entries.length; k++) {
			var liveEntry = liveIndex.entries[k];
			var liveParent = liveEntry.node.parentElement;
			var isEphemeralEntry = !!(liveParent && liveParent.closest && liveParent.closest("[data-ephemeral-replacement='1']"));
			var liveLength = liveEntry.end - liveEntry.start;
			if (liveStart === null && liveEntry.node === range.startContainer) {
				if (isEphemeralEntry && range.startOffset > 0 && range.startOffset < liveLength) {
					liveStart = liveEntry.start;
				} else {
					liveStart = liveEntry.start + range.startOffset;
				}
			}
			if (liveEntry.node === range.endContainer) {
				if (isEphemeralEntry && range.endOffset > 0 && range.endOffset < liveLength) {
					liveEnd = liveEntry.end;
				} else {
					liveEnd = liveEntry.start + range.endOffset;
				}
			}
		}

		selection.removeAllRanges();

		updateLineHeightProperty(root);
		if (liveStart !== null && liveEnd !== null && liveEnd > liveStart) {
			wrapRange(liveIndex.entries, liveStart, liveEnd, args.annotationID, args.color);
		} else {
			wrapRange(liveIndex.entries, selector.startOffset, selector.endOffset, args.annotationID, args.color);
		}
		applyOverlapUnderlines(root);

		return toBase64(
			JSON.stringify({
				annotationID: args.annotationID,
				color: args.color,
				quoteExact: selector.quoteExact,
				quotePrefix: selector.quotePrefix,
				quoteSuffix: selector.quoteSuffix,
				rootSelector: selector.rootSelector,
				startOffset: selector.startOffset,
				endOffset: selector.endOffset,
				chapterTitle: selector.chapterTitle
			})
		);
	}

	// ---- Bridge wiring: selectionchange -> textWasSelected, tap -> annotationWasTapped
	//
	// Debounced the same way find-in-page-adjacent interaction handling in
	// this codebase already coalesces bursty events, just with a plain
	// setTimeout here rather than a queue that needs to survive
	// backgrounding -- this only needs to survive the handful of
	// selectionchange events a single drag emits.
	var SELECTION_DEBOUNCE_MS = 150;
	var selectionDebounceTimer = null;
	var currentSelectionChangeListener = null;

	function postMessage(name, payload) {
		try {
			if (global.webkit && global.webkit.messageHandlers && global.webkit.messageHandlers[name]) {
				global.webkit.messageHandlers[name].postMessage(payload);
			}
		} catch (e) {
			// messageHandler not installed (e.g. Settings theme preview, which
			// renders article HTML without the full WebViewController bridge)
			// -- selection capture simply does nothing there, same fail-quiet
			// shape as processPage's runStep wrapper in main.js.
		}
	}

	function reportSelectionState(rootSelector) {
		var root = document.querySelector(rootSelector);
		var selection = global.getSelection ? global.getSelection() : null;

		// Posting {cleared: true} here (rather than just returning
		// silently, as before) lets the native side reset its cached
		// "is there currently a highlightable selection" flag --
		// needed by PreloadedWebView.buildMenu(with:) in native-menu
		// mode, which has no other way to know a selection was
		// dismissed/collapsed since its last build. The popup path
		// (WebViewController.textWasSelected) simply ignores
		// {cleared: true} payloads, since it has nothing to dismiss
		// that wasn't already dismissed when a swatch was tapped.
		if (!root || !selection || selection.rangeCount === 0 || selection.isCollapsed) {
			postMessage("textWasSelected", { cleared: true });
			return;
		}

		var range = selection.getRangeAt(0);
		if (!root.contains(range.commonAncestorContainer)) {
			postMessage("textWasSelected", { cleared: true });
			return;
		}

		var text = range.toString();
		if (!text || !text.trim().length) {
			postMessage("textWasSelected", { cleared: true });
			return;
		}

		var rect = range.getBoundingClientRect();
		postMessage("textWasSelected", {
			x: rect.x,
			y: rect.y,
			width: rect.width,
			height: rect.height
		});
	}

	function handleSelectionChange(options) {
		options = options || {};
		var rootSelector = options.rootSelector || DEFAULT_ROOT_SELECTOR;

		if (selectionDebounceTimer) {
			clearTimeout(selectionDebounceTimer);
			selectionDebounceTimer = null;
		}

		// In nativeMenu mode, iOS invokes buildMenu(with:) almost immediately
		// on double-tap and only reads a boolean flag in Swift (no popover is
		// presented), so report synchronously without the 150ms debounce.
		if (options.mode === "nativeMenu") {
			reportSelectionState(rootSelector);
			return;
		}

		selectionDebounceTimer = setTimeout(function () {
			selectionDebounceTimer = null;
			reportSelectionState(rootSelector);
		}, SELECTION_DEBOUNCE_MS);
	}

	function handleAnnotationTap(event) {
		// Matches either wrapper kind: a highlighted mark.nnw-highlight,
		// or an edit-only span.nnw-edit-only (see wrapEditOnlyTextNode) --
		// a corrected span whose highlight has been turned off must stay
		// tappable, not just the highlighted case.
		var target = event.target && event.target.closest
			? event.target.closest("mark." + HIGHLIGHT_CLASS + ", span." + EDIT_ONLY_CLASS)
			: null;
		if (!target) return;

		var annotationID = target.getAttribute("data-annotation-id");
		if (!annotationID) return;

		event.preventDefault();
		postMessage("annotationWasTapped", { annotationID: annotationID });
	}

	// Wires the two DOM listeners above. Safe to call more than once per
	// document (e.g. if a future caller re-inits after a partial content
	// swap) -- document-level listeners aren't duplicated meaningfully
	// enough to matter here, but init is still named/idempotent-in-intent
	// rather than folded into top-level script execution, so a future
	// caller has an explicit, single place to hook re-initialization into.
	function initAnnotations(options) {
		if (typeof options === "string") {
			try {
				options = JSON.parse(fromBase64(options));
			} catch (e) {
				options = {};
			}
		}
		options = options || {};
		// mode "off" means selecting text shouldn't offer to create a
		// highlight at all -- skip wiring selectionchange entirely rather
		// than wiring it and having the native side ignore its messages,
		// so there's no background work (or stray textWasSelected
		// traffic) for a mode the person has turned off. The click
		// listener below is unaffected by mode: tapping an *existing*
		// highlight to view/edit it must always work regardless of how
		// (or whether) new highlights can currently be created.
		if (currentSelectionChangeListener) {
			document.removeEventListener("selectionchange", currentSelectionChangeListener);
			currentSelectionChangeListener = null;
		}
		if (selectionDebounceTimer) {
			clearTimeout(selectionDebounceTimer);
			selectionDebounceTimer = null;
		}
		if (options.mode !== "off") {
			currentSelectionChangeListener = function () {
				handleSelectionChange(options);
			};
			document.addEventListener("selectionchange", currentSelectionChangeListener);
		}
		document.addEventListener("click", handleAnnotationTap);
	}

	// evaluateJavaScript-callable wrapper around renderAnnotations: takes a
	// base64-encoded JSON array of annotations, returns the base64-encoded
	// JSON {moved, orphanedIDs} report. Called by WebViewController once,
	// after DOMContentLoaded, with the full annotation set fetched for the
	// current article.
	function revertEphemeralReplacements(root) {
		var container = root || document.querySelector(DEFAULT_ROOT_SELECTOR);
		if (!container || !container.querySelectorAll) return 0;
		var spans = container.querySelectorAll("[data-ephemeral-replacement='1']");
		var reverted = 0;
		for (var i = 0; i < spans.length; i += 1) {
			var span = spans[i];
			var originalText = span.getAttribute("data-original-text");
			if (originalText === null || !span.parentNode) continue;
			span.parentNode.replaceChild(document.createTextNode(originalText), span);
			reverted += 1;
		}
		if (reverted > 0 && container.normalize) {
			container.normalize();
		}
		return reverted;
	}

	function applyEphemeralReplacementsEncoded(encodedArgs) {
		try {
			var items = JSON.parse(fromBase64(encodedArgs));
			if (!Array.isArray(items) || !items.length) return 0;
			var root = document.querySelector(DEFAULT_ROOT_SELECTOR);
			if (!root) return 0;
			var sorted = items.slice().sort(function (a, b) {
				return (b.startOffset || 0) - (a.startOffset || 0);
			});
			var index = buildTextIndex(root);
			var applied = 0;
			sorted.forEach(function (item) {
				if (typeof item.startOffset !== "number" || typeof item.endOffset !== "number" || typeof item.replacementText !== "string") return;
				var range = resolveDOMRange(index.entries, item.startOffset, item.endOffset);
				if (!range) return;

				var startWrap = range.startContainer.parentElement && range.startContainer.parentElement.closest
					? range.startContainer.parentElement.closest("[data-annotation-id]")
					: null;
				var endWrap = range.endContainer.parentElement && range.endContainer.parentElement.closest
					? range.endContainer.parentElement.closest("[data-annotation-id]")
					: null;

				function makeEphemeralSpan(originalText, replacementText) {
					var span = document.createElement("span");
					span.setAttribute("data-ephemeral-replacement", "1");
					span.setAttribute("data-original-text", originalText);
					span.textContent = replacementText;
					return span;
				}

				if (startWrap || endWrap) {
					// Manual one-off text edits always win over automatic text replacement rules.
					var isManualTextEdit = (startWrap && startWrap.getAttribute("data-text-edit") === "1") ||
						(endWrap && endWrap.getAttribute("data-text-edit") === "1");
					if (isManualTextEdit) {
						if (root.normalize) root.normalize();
						index = buildTextIndex(root);
						return;
					}
					// Inside a single plain highlight's text node: wrap replacement while preserving <mark> and original text.
					if (startWrap && startWrap === endWrap && range.startContainer === range.endContainer && range.startContainer.nodeType === 3) {
						var textNode = range.startContainer;
						var value = textNode.nodeValue || "";
						var beforeText = value.slice(0, range.startOffset);
						var originalText = value.slice(range.startOffset, range.endOffset);
						var afterText = value.slice(range.endOffset);
						var frag = document.createDocumentFragment();
						if (beforeText) frag.appendChild(document.createTextNode(beforeText));
						frag.appendChild(makeEphemeralSpan(originalText, item.replacementText));
						if (afterText) frag.appendChild(document.createTextNode(afterText));
						textNode.parentNode.replaceChild(frag, textNode);
						applied += 1;
						index = buildTextIndex(root);
					}
					// Cross-boundary overlap: normalize any splitText nodes and refresh index before skipping.
					if (root.normalize) root.normalize();
					index = buildTextIndex(root);
					return;
				}

				var ancestor = range.commonAncestorContainer;
				if (ancestor && ancestor.nodeType === 1 && ancestor.querySelector && ancestor.querySelector("[data-annotation-id]")) {
					// Range wraps an existing <mark>/annotation span; check if it actually intersects it.
					var wrappers = ancestor.querySelectorAll("[data-annotation-id]");
					for (var i = 0; i < wrappers.length; i += 1) {
						if (range.intersectsNode && range.intersectsNode(wrappers[i])) {
							if (root.normalize) root.normalize();
							index = buildTextIndex(root);
							return;
						}
					}
				}

				var originalRangeText = range.toString();
				range.deleteContents();
				range.insertNode(makeEphemeralSpan(originalRangeText, item.replacementText));
				applied += 1;
				index = buildTextIndex(root);
			});
			return applied;
		} catch (e) {
			return 0;
		}
	}

	function renderAnnotationsEncoded(encodedArgs) {
		var annotations;
		try {
			annotations = JSON.parse(fromBase64(encodedArgs));
		} catch (e) {
			return toBase64(JSON.stringify({ moved: [], orphanedIDs: [] }));
		}
		var report = renderAnnotations(annotations);
		return toBase64(JSON.stringify(report));
	}

	// Computes what applying one text edit (originalText -> replacementText
	// over [annotationToEdit.startOffset, annotationToEdit.endOffset)) would
	// do, without mutating the DOM -- the "plan" step
	// AnnotationEditorView's Save button (and, later, the rule-table
	// engine's first-run pass) needs before it can persist anything, since
	// the actual DOM mutation happens afterward via the normal
	// renderAnnotations pass once the edit row itself has round-tripped
	// through the database. See docs/annotations.md, "Applying edits".
	//
	// args: {
	//   annotationToEditID, startOffset, endOffset, replacementLength,
	//   otherAnnotations: [{annotationID, startOffset, endOffset}],
	//   rootSelector
	// }
	// (startOffset/endOffset/otherAnnotations are all in the current,
	// already-resolved coordinate space -- the caller resolves the row
	// being edited and every other row against the live DOM via the normal
	// renderAnnotationsEncoded pass first, the same "resolve before
	// touching anything" ordering annotationWasTapped's fetch-then-edit
	// flow already follows.)
	//
	// Returns either:
	//   { status: "overlap", conflictingAnnotationID }
	//   { status: "ok", delta, shifted: [{annotationID, startOffset,
	//     endOffset, quoteExact, quotePrefix, quoteSuffix, chapterTitle}] }
	function computeTextEditPlan(args) {
		var rootSelector = args.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector);
		if (!root) {
			return { status: "ok", delta: 0, shifted: [] };
		}

		var others = args.otherAnnotations || [];
		for (var i = 0; i < others.length; i++) {
			var other = others[i];
			if (args.startOffset < other.endOffset && other.startOffset < args.endOffset) {
				return { status: "overlap", conflictingAnnotationID: other.annotationID };
			}
		}

		var originalLength = args.endOffset - args.startOffset;
		var delta = args.replacementLength - originalLength;

		var index = buildTextIndex(root);
		// Heading offsets computed against the *current* (pre-edit) DOM,
		// then shifted by delta for any heading after the edit -- headings
		// themselves aren't moved by a text edit's DOM mutation (the edit
		// only ever touches non-heading article body text; an edit's own
		// span is checked for overlap against every other annotation
		// above, and a heading element itself was never a valid edit
		// target since edits only ever originate from an existing
		// highlight's own span), so their titles are unchanged -- only the
		// offset each heading sits at within the combined text needs the
		// same +delta shift every other row gets.
		var headingIndex = buildHeadingIndex(root, index.entries);

		function chapterTitleAtNewOffset(newOffset) {
			var best = null;
			for (var h = 0; h < headingIndex.length; h++) {
				var headingOffset = headingIndex[h].offset >= args.endOffset
					? headingIndex[h].offset + delta
					: headingIndex[h].offset;
				if (headingOffset <= newOffset) {
					best = headingIndex[h].title;
				} else {
					break;
				}
			}
			return best;
		}

		// Simulate the post-edit text without touching the DOM: splice the
		// replacement's length in place of the edited span in the current
		// text. Only the length matters for re-slicing every other row's
		// quote/prefix/suffix (their own text is untouched by this edit),
		// so a same-length placeholder run stands in for the real
		// replacement text -- avoids needing args.replacementText here at
		// all, keeping this entry point's argument shape (and therefore
		// what a person could probe about their own text) minimal.
		var replacementSlice = typeof args.replacementText === "string"
			? args.replacementText
			: new Array(args.replacementLength + 1).join("\u0000");
		var newText = index.text.slice(0, args.startOffset) + replacementSlice + index.text.slice(args.endOffset);

		var shifted = [];
		if (delta !== 0) {
			for (var j = 0; j < others.length; j++) {
				var candidate = others[j];
				if (candidate.startOffset < args.endOffset) continue;
				var newStart = candidate.startOffset + delta;
				var newEnd = candidate.endOffset + delta;
				shifted.push({
					annotationID: candidate.annotationID,
					startOffset: newStart,
					endOffset: newEnd,
					quoteExact: newText.slice(newStart, newEnd),
					quotePrefix: newText.slice(Math.max(0, newStart - CONTEXT_CHARS), newStart),
					quoteSuffix: newText.slice(newEnd, newEnd + CONTEXT_CHARS),
					chapterTitle: chapterTitleAtNewOffset(newStart)
				});
			}
		}

		return { status: "ok", delta: delta, shifted: shifted };
	}

	function computeTextEditPlanEncoded(encodedArgs) {
		var args;
		try {
			args = JSON.parse(fromBase64(encodedArgs));
		} catch (e) {
			return toBase64(JSON.stringify({ status: "ok", delta: 0, shifted: [] }));
		}
		return toBase64(JSON.stringify(computeTextEditPlan(args)));
	}

	// The inverse of computeTextEditPlan, for deleting a row that carries a
	// text edit (docs/annotations.md, "Reverting an edit"). Non-mutating:
	// WebViewController calls it before revertTextEdit, while the live DOM
	// still shows replacementText, persists the result, and only then
	// reverts the DOM.
	//
	// Coordinate space: saving an edit shifts every row at or after the
	// edit's end by delta, so after a save those rows are stored in the
	// space of the live (edited) DOM, where the replacement occupies
	// [startOffset, startOffset + replacementText.length). The edit row's own
	// endOffset is not used: it still describes the original span. A row is
	// shifted back when it starts at or after the replacement's end, by
	// delta = originalText.length - replacementText.length, and its
	// quote/prefix/suffix are re-sliced from the simulated reverted text
	// (originalText spliced over the replacement span).
	//
	// args: {
	//   annotationID, startOffset, originalText, replacementText,
	//   otherAnnotations: [{annotationID, startOffset, endOffset}],
	//   rootSelector
	// }
	//
	// Returns { status: "ok", delta, shifted: [...] } in the same shape as
	// computeTextEditPlan, or { status: "mismatch", delta: 0, shifted: [] }
	// when the live text at the replacement span is not replacementText (the
	// DOM and the stored row disagree, so nothing is shifted and the quote
	// fallback in renderAnnotations remains the safety net).
	function computeRevertPlan(args) {
		var rootSelector = args.rootSelector || DEFAULT_ROOT_SELECTOR;
		var root = document.querySelector(rootSelector);
		if (!root) {
			return { status: "ok", delta: 0, shifted: [] };
		}

		var originalText = args.originalText || "";
		var replacementText = args.replacementText || "";
		var delta = originalText.length - replacementText.length;
		var replacementEnd = args.startOffset + replacementText.length;

		var index = buildTextIndex(root);
		if (index.text.slice(args.startOffset, replacementEnd) !== replacementText) {
			return { status: "mismatch", delta: 0, shifted: [] };
		}
		if (delta === 0) {
			return { status: "ok", delta: 0, shifted: [] };
		}

		var headingIndex = buildHeadingIndex(root, index.entries);
		function chapterTitleAtNewOffset(newOffset) {
			var best = null;
			for (var h = 0; h < headingIndex.length; h++) {
				var headingOffset = headingIndex[h].offset >= replacementEnd
					? headingIndex[h].offset + delta
					: headingIndex[h].offset;
				if (headingOffset <= newOffset) {
					best = headingIndex[h].title;
				} else {
					break;
				}
			}
			return best;
		}

		var newText = index.text.slice(0, args.startOffset) + originalText + index.text.slice(replacementEnd);

		var others = args.otherAnnotations || [];
		var shifted = [];
		for (var j = 0; j < others.length; j++) {
			var candidate = others[j];
			if (candidate.startOffset < replacementEnd) continue;
			var newStart = candidate.startOffset + delta;
			var newEnd = candidate.endOffset + delta;
			shifted.push({
				annotationID: candidate.annotationID,
				startOffset: newStart,
				endOffset: newEnd,
				quoteExact: newText.slice(newStart, newEnd),
				quotePrefix: newText.slice(Math.max(0, newStart - CONTEXT_CHARS), newStart),
				quoteSuffix: newText.slice(newEnd, newEnd + CONTEXT_CHARS),
				chapterTitle: chapterTitleAtNewOffset(newStart)
			});
		}

		return { status: "ok", delta: delta, shifted: shifted };
	}

	function computeRevertPlanEncoded(encodedArgs) {
		var args;
		try {
			args = JSON.parse(fromBase64(encodedArgs));
		} catch (e) {
			return toBase64(JSON.stringify({ status: "ok", delta: 0, shifted: [] }));
		}
		return toBase64(JSON.stringify(computeRevertPlan(args)));
	}

	// Returns rootSelector's full canonicalized inner text -- the same
	// text buildTextIndex produces for every other offset-based
	// operation in this file, exposed read-only so Swift-side code (the
	// rule-driven text-replacement engine, TextReplacementRuleEngine in
	// the Articles module -- see docs/annotations.md's "Storage shape")
	// can run its matching pass against exactly the coordinate space its
	// resulting offsets need to land in, without duplicating any
	// DOM-walking logic on the Swift side. Non-mutating, like
	// computeTextEditPlan.
	function getArticleText(rootSelector) {
		var root = document.querySelector(rootSelector || DEFAULT_ROOT_SELECTOR);
		if (!root) return "";
		return buildTextIndex(root).text;
	}

	var Annotations = {
		// Exposed for the Swift-callable entry points.
		renderAnnotations: renderAnnotations,
		renderAnnotationsEncoded: renderAnnotationsEncoded,
		applyEphemeralReplacementsEncoded: applyEphemeralReplacementsEncoded,
		revertEphemeralReplacements: revertEphemeralReplacements,
		addAnnotationHighlight: addAnnotationHighlight,
		removeAnnotationHighlight: removeAnnotationHighlight,
		revertTextEdit: revertTextEdit,
		updateAnnotationColor: updateAnnotationColor,
		addHighlightFromSelection: addHighlightFromSelection,
		initAnnotations: initAnnotations,
		scrollToAnnotation: scrollToAnnotation,
		computeTextEditPlanEncoded: computeTextEditPlanEncoded,
		computeRevertPlanEncoded: computeRevertPlanEncoded,
		getArticleText: getArticleText,

		// Exposed for headless unit testing (annotations.test.js) of the
		// pure algorithm pieces without needing to drive the whole
		// render/wrap pipeline through a real document.
		_internal: {
			buildTextIndex: buildTextIndex,
			resolveAnnotation: resolveAnnotation,
			findAllOccurrences: findAllOccurrences,
			scoreCandidate: scoreCandidate,
			similarity: similarity,
			wrapRange: wrapRange,
			wrapDOMRange: wrapDOMRange,
			wrapEditOnlyDOMRange: wrapEditOnlyDOMRange,
			resolveDOMRange: resolveDOMRange,
			updateLineHeightProperty: updateLineHeightProperty,
			applyTextEdit: applyTextEdit,
			unwrapAnnotation: unwrapAnnotation,
			selectorForRange: selectorForRange,
			buildHeadingIndex: buildHeadingIndex,
			nearestChapterTitle: nearestChapterTitle,
			computeTextEditPlan: computeTextEditPlan,
			computeRevertPlan: computeRevertPlan,
			annotationWrapperSelector: annotationWrapperSelector,
			HIGHLIGHT_CLASS: HIGHLIGHT_CLASS,
			EDIT_ONLY_CLASS: EDIT_ONLY_CLASS,
			SIMILARITY_FLOOR: SIMILARITY_FLOOR,
			CONTEXT_CHARS: CONTEXT_CHARS
		}
	};

	global.Annotations = Annotations;

	if (typeof module !== "undefined" && module.exports) {
		module.exports = Annotations;
	}
})(typeof window !== "undefined" ? window : globalThis);
