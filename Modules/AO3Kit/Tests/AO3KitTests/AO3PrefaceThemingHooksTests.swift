//
//  AO3PrefaceThemingHooksTests.swift
//  AO3KitTests
//
//  Verifies stable theme styling hooks on AO3PrefaceRenderer output:
//  shared .ao3Preface class, .nectarButton + .ao3SeriesNavLink on tappable
//  series nav links, .ao3SeriesNavSep wrapper around middots, and
//  .ao3SeriesNavDisabled on inactive endpoints.
//

import Testing
import RSParser
@testable import AO3Kit

@Suite("AO3PrefaceThemingHooks")
struct AO3PrefaceThemingHooksTests {

	@Test("Preface container carries shared ao3Preface class for both fetched and synthetic IDs")
	func prefaceContainerHasSharedClass() throws {
		let data = AO3PrefaceData(
			rows: [AO3PrefaceRow(label: "Rating:", values: [AO3TagEntry(text: "General Audiences")], kind: "rating")],
			statsRows: []
		)

		let fetched = try #require(AO3PrefaceRenderer.html(id: "ao3Preface", data: data))
		let synthetic = try #require(AO3PrefaceRenderer.html(id: "ao3SyntheticPreface", data: data))

		#expect(fetched.contains("<div id='ao3Preface' class='ao3Preface'>"))
		#expect(synthetic.contains("<div id='ao3SyntheticPreface' class='ao3Preface'>"))
	}

	@Test("Series nav emits nectarButton, ao3SeriesNavLink, ao3SeriesNavSep, and ao3SeriesNavDisabled")
	func seriesNavEmitsThemeHooks() throws {
		let entry = ParsedSeriesEntry(
			name: "Chronicles",
			index: 2,
			ao3ID: "1001",
			previousWorkURL: "https://archiveofourown.org/works/111",
			nextWorkURL: nil
		)
		let footer = try #require(AO3PrefaceRenderer.seriesFooterHTML(entries: [entry]))

		#expect(footer.contains("class='nectarButton ao3SeriesNavLink' href='nectar-series:first?ao3id=1001'"))
		#expect(footer.contains("class='nectarButton ao3SeriesNavLink' href='nectar-series:previous?ao3id=1001&amp;workurl=https://archiveofourown.org/works/111'"))
		#expect(footer.contains("<span class='ao3SeriesNavSep' aria-hidden='true'> · </span>"))
		#expect(footer.contains("<span class='ao3SeriesNavDisabled'>Next</span>"))
	}

	@Test("Preface series nav uses inline ao3SeriesNavLink without nectarButton")
	func prefaceSeriesNavOmitsNectarButton() throws {
		let seriesEntry = AO3TagEntry(
			text: "Chronicles",
			href: "https://archiveofourown.org/series/1001",
			prefix: "Part 2 of ",
			ao3ID: "1001",
			previousWorkURL: "https://archiveofourown.org/works/111",
			nextWorkURL: nil,
			index: 2
		)
		let data = AO3PrefaceData(
			rows: [AO3PrefaceRow(label: "Series:", values: [seriesEntry], isSeriesNavigation: true, kind: "series")],
			statsRows: []
		)

		let html = try #require(AO3PrefaceRenderer.html(id: "ao3Preface", data: data))
		#expect(html.contains("class='ao3SeriesNavLink' href='nectar-series:first?ao3id=1001'"))
		#expect(!html.contains("nectarButton"))
	}
}
