//
//  RSWebReliabilityTests.swift
//  RSWebTests
//

import Foundation
import Testing
@testable import RSWeb

@Suite("RSWeb Reliability")
struct RSWebReliabilityTests {

	@Test func networkMonitorAssumesConnectedBeforeFirstPathUpdate() {
		let monitor = NetworkMonitor()
		#expect(monitor.isConnected == true)
	}

	@MainActor
	@Test func downloadSessionCompletesImmediatelyForEmptyBatch() {
		final class StubDelegate: DownloadSessionDelegate {
			var didCompleteCount = 0

			func downloadSession(_ downloadSession: DownloadSession, conditionalGetInfoFor: URL) -> HTTPConditionalGetInfo? { nil }
			func downloadSession(_ downloadSession: DownloadSession, didReceiveResponse url: URL) {}
			func downloadSession(_ downloadSession: DownloadSession, didSkip url: URL, reason: String) {}
			func downloadSession(_ downloadSession: DownloadSession, downloadDidComplete: URL, response: URLResponse?, data: Data, error: NSError?) {}
			func downloadSession(_ downloadSession: DownloadSession, shouldContinueAfterReceivingData: Data, url: URL) -> Bool { true }
			func downloadSession(_ downloadSession: DownloadSession, httpError statusCode: Int, url: URL) {}
			func downloadSession(_ downloadSession: DownloadSession, didFollowRedirectFor url: URL, from fromURL: URL, to toURL: URL, statusCode: Int) {}
			func downloadSessionDidComplete(_ downloadSession: DownloadSession) {
				didCompleteCount += 1
			}
		}

		let delegate = StubDelegate()
		let session = DownloadSession(delegate: delegate)
		session.download([])
		#expect(delegate.didCompleteCount == 1)
	}

	@MainActor
	@Test func downloaderAllowsReentrantDownloadForSameURLFromCallback() async {
		TestingURLProtocol.reset()
		defer { TestingURLProtocol.reset() }

		let host = "reentrant-\(UUID().uuidString.lowercased()).example.test"
		let url = URL(string: "https://\(host)/feed.xml")!
		TestingURLProtocol.responses[host] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data("ok".utf8),
			headers: ["Content-Type": "text/plain"]
		)

		let secondCompleted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			Downloader.shared.download(
				url,
				shouldCache: { _, _ in false },
				{ _, _ in
					Downloader.shared.download(
						url,
						shouldCache: { _, _ in false },
						{ secondResponse, secondError in
							let ok = secondError == nil && secondResponse.data == Data("ok".utf8)
							continuation.resume(returning: ok)
						}
					)
				}
			)
		}

		#expect(secondCompleted == true)
	}

	@MainActor
	@Test func downloaderNormalizesUppercaseIHostCooldownConsistently() throws {
		let lowerHost = "i-\(UUID().uuidString.lowercased()).example.test"
		let upperHost = lowerHost.uppercased(with: localeForLowercasing)
		let url = try #require(URL(string: "https://\(upperHost)/page"))
		let response = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "90"]))

		Downloader.shared.recordRateLimit(url: url, response: response)
		defer { Downloader.shared.clearCooldown(forHost: upperHost) }

		#expect(Downloader.shared.cooldownResumeDate(forHost: lowerHost) != nil)
		#expect(Downloader.shared.cooldownResumeDate(forHost: upperHost) != nil)
	}

	@MainActor
	@Test func downloaderPreservesLonger429CooldownAgainstShorterOverwrite() throws {
		let host = "monotonic-\(UUID().uuidString.lowercased()).example.test"
		let url = try #require(URL(string: "https://\(host)/page"))
		let longResponse = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "3600"]))
		let shortResponse = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "60"]))

		Downloader.shared.recordRateLimit(url: url, response: longResponse)
		defer { Downloader.shared.clearCooldown(forHost: host) }

		let longResumeDate = try #require(Downloader.shared.cooldownResumeDate(forHost: host))
		Downloader.shared.recordRateLimit(url: url, response: shortResponse)
		let afterShortResumeDate = try #require(Downloader.shared.cooldownResumeDate(forHost: host))

		#expect(afterShortResumeDate == longResumeDate)
	}
}
