//
//  AO3HostAllowlistParityTests.swift
//  AO3KitTests
//

import Foundation
import Testing
@testable import AO3Kit

@Suite("AO3Link host allowlist parity")
struct AO3HostAllowlistParityTests {

	@Test("recognizes www.archiveofourown.gay and www.archive.transformativeworks.org")
	func recognizesExtendedAO3Hosts() {
		let gayURL = URL(string: "https://www.archiveofourown.gay/works/12345")!
		let otwURL = URL(string: "https://www.archive.transformativeworks.org/works/12345")!
		let downloadURL = URL(string: "https://download.archiveofourown.org/downloads/12345/story.epub")!

		#expect(AO3Link.isAO3Host(gayURL) == true)
		#expect(AO3Link.isAO3Host(otwURL) == true)
		#expect(AO3Link.isAO3Host(downloadURL) == true)
		#expect(AO3Link.credentialHosts.contains("www.archiveofourown.gay"))
		#expect(AO3Link.credentialHosts.contains("www.archive.transformativeworks.org"))
		#expect(!AO3Link.credentialHosts.contains("download.archiveofourown.org"))
	}
}
