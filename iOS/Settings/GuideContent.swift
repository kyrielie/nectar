//
//  GuideContent.swift
//  NetNewsWire-iOS
//
//  Hand-maintained copy for the interactive Guide tour (`GuideTourCoordinator`
//  and `GuideOverlayView`) plus the temporary 2-chapter sample work used
//  during the tour. Edit titles, body text, and sample prose freely here.
//

import Foundation

enum GuideDestination: Sendable, Equatable {
	case shelves
	case sampleTimeline
	case sampleReader
}

struct GuidePage: Identifiable, Sendable {
	let id: String
	let actLabel: String
	let title: String
	let body: String
	let destination: GuideDestination
	let anchor: GuideAnchorID?

	init(
		id: String,
		actLabel: String = "Guide",
		title: String,
		body: String,
		destination: GuideDestination = .shelves,
		anchor: GuideAnchorID? = nil
	) {
		self.id = id
		self.actLabel = actLabel
		self.title = title
		self.body = body
		self.destination = destination
		self.anchor = anchor
	}
}

enum GuideContent {

	// MARK: - Guided Tour Steps (edit copy here)

	static let pages: [GuidePage] = [
		// Act 1: Library & Shelves
		GuidePage(
			id: "library-smart-shelves",
			actLabel: "Library",
			title: "Your Library & Smart Shelves",
			body: "Smart Shelves keep your Unread, Read Later, and Loved works in one place—whether they came from Archive of Our Own or RSS feeds.",
			destination: .shelves,
			anchor: .smartShelves
		),
		GuidePage(
			id: "library-smart-add",
			actLabel: "Library",
			title: "Add Works & Feeds",
			body: "Tap + anytime to paste AO3 work or series links, subscribe to feeds, or import OPML and EPUB files.",
			destination: .shelves,
			anchor: .addButton
		),

		// Act 2: Timeline
		GuidePage(
			id: "timeline-filter",
			actLabel: "Timeline",
			title: "Filter & Search",
			body: "Inside any shelf, use the filter button to hide read works, or pull down to search by title, author, fandom, or tags.",
			destination: .sampleTimeline,
			anchor: .timelineFilter
		),
		GuidePage(
			id: "timeline-actions",
			actLabel: "Timeline",
			title: "Quick Triage",
			body: "Swipe any work to mark it Read, save it to Read Later, or Love it—and optionally leave Kudos on AO3 automatically.",
			destination: .sampleTimeline,
			anchor: .firstTimelineRow
		),

		// Act 3: Reader
		GuidePage(
			id: "reader-themes",
			actLabel: "Reader",
			title: "Themes & Typography",
			body: "Open the Theme menu to switch palettes, adjust fonts and margins, or toggle creator workskins to suit your eyes.",
			destination: .sampleReader,
			anchor: .readerThemeButton
		),
		GuidePage(
			id: "reader-annotations",
			actLabel: "Reader",
			title: "Highlights, Notes & Text Fixes",
			body: "Select any passage to highlight it or attach a note that stays across re-reads. You can also set up automatic Text Replacements in Settings.",
			destination: .sampleReader,
			anchor: .readerBody
		),
		GuidePage(
			id: "reader-toc-export",
			actLabel: "Reader",
			title: "Chapters & Offline Export",
			body: "Jump between chapters with the Table of Contents, read offline anytime, or export clean EPUB 3.3 files from the Share menu.",
			destination: .sampleReader,
			anchor: .readerTocButton
		),

		// Wrap-up
		GuidePage(
			id: "guide-wrap-up",
			actLabel: "All Set",
			title: "Make Nectar Yours",
			body: "Visit Settings anytime for Reading Time limits, AO3 sign-in, and backup—or to replay this tour. This sample work will be cleaned up automatically.",
			destination: .sampleReader,
			anchor: nil
		)
	]

	// MARK: - Temporary Sample Work Content (deleted automatically when tour ends)

	static let sampleWorkTitle = "Welcome to Nectar"

	static let sampleWorkSummaryHTML = "<p>A short two-chapter sample work created for the Nectar Guide tour. It is removed automatically when the tour ends.</p>"

	static let sampleWorkHTML = """
	<div id="workskin">
	  <div id="chapters">
	    <div class="chapter" id="chapter-1">
	      <div class="chapter preface group">
	        <h2 class="heading">Chapter 1: Getting Settled</h2>
	      </div>
	      <div class="userstuff module">
	        <p>Welcome to Nectar—a quiet, offline-first home for your favorite stories and feeds. Everything in the reader is designed to stay out of your way while keeping powerful tools one tap away.</p>
	        <p>Try switching themes, adjusting margins, or selecting a sentence to leave a highlight. Any changes you make to this sample work are discarded as soon as the tour finishes.</p>
	      </div>
	    </div>
	    <div class="chapter" id="chapter-2">
	      <div class="chapter preface group">
	        <h2 class="heading">Chapter 2: Ready to Read</h2>
	      </div>
	      <div class="userstuff module">
	        <p>Multi-chapter works automatically build a Table of Contents so you can jump straight to any chapter or pick up right where you left off.</p>
	        <p>When you close this guide, Nectar will clean up this sample shelf and return you to your library.</p>
	      </div>
	    </div>
	  </div>
	</div>
	"""
}
