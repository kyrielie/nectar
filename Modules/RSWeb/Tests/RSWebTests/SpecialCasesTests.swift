//
//  SpecialCasesTests.swift
//  RSWebTests
//
//  Created by Brent Simmons on 6/27/26.
//

import Testing
import Foundation
@testable import RSWeb

struct SpecialCasesTests {

	@Test func isRedditURLMatchesSubdomains() {
		#expect(URL(string: "https://www.reddit.com/r/swift/.rss")!.isRedditURL)
		#expect(URL(string: "https://old.reddit.com/r/swift/.rss")!.isRedditURL)
		#expect(URL(string: "https://np.reddit.com/r/swift/.rss")!.isRedditURL)
		#expect(URL(string: "https://reddit.com/r/swift/.rss")!.isRedditURL)
	}

	@Test func isRedditURLRejectsLookalikes() {
		#expect(!URL(string: "https://notreddit.com/feed")!.isRedditURL)
		#expect(!URL(string: "https://reddit.com.evil.example/feed")!.isRedditURL)
		#expect(!URL(string: "https://example.com/r/reddit.com")!.isRedditURL)
	}

	@Test func isYoutubeURLMatchesSubdomains() {
		#expect(URL(string: "https://youtube.com/watch?v=1")!.isYoutubeURL)
		#expect(URL(string: "https://www.youtube.com/feeds/videos.xml")!.isYoutubeURL)
		#expect(URL(string: "https://m.youtube.com/watch?v=1")!.isYoutubeURL)
	}

	@Test func isYoutubeURLRejectsLookalikes() {
		#expect(!URL(string: "https://notyoutube.example.com/feed")!.isYoutubeURL)
		#expect(!URL(string: "https://youtube.com.evil.example/feed")!.isYoutubeURL)
		#expect(!URL(string: "https://example.com/youtube.com")!.isYoutubeURL)
	}
}
