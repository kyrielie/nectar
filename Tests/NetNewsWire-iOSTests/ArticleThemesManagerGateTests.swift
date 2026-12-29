//
//  ArticleThemesManagerGateTests.swift
//  NetNewsWire-iOSTests
//
//  The theme gate in `ArticleThemesManager.updateCurrentTheme`: a measured
//  theme switches synchronously, an unmeasured one waits for its measurement, a stale
//  result is dropped, repeated file-presenter callbacks start one measurement, and the
//  launch path assigns scanner colors at once and corrects once. The measurer is
//  injected, so no web view is involved. Uses bundled themes, so it needs the app
//  host's `Bundle.main`. Written without being run in Xcode.
//

import Testing
import Foundation
import UIKit
@testable import Nectar
@testable import ArticleTheming

@MainActor @Suite(.serialized) struct ArticleThemesManagerGateTests {

	// MARK: Helpers

	private final class StubNameStorage: ArticleThemeNameStoring, @unchecked Sendable {
		var currentThemeName: String?
	}

	private final class Counter: @unchecked Sendable {
		var value = 0
	}

	/// A measurer that does not return until `open()` is called.
	@MainActor private final class MeasurerGate {
		private var waiting = [CheckedContinuation<Void, Never>]()
		private var isOpen = false
		private(set) var calls = 0

		func wait() async {
			calls += 1
			if isOpen {
				return
			}
			await withCheckedContinuation { waiting.append($0) }
		}

		func open() {
			isOpen = true
			let pending = waiting
			waiting = []
			pending.forEach { $0.resume() }
		}
	}

	private static func measurement(page: String) -> ArticleThemeColorMeasurement {
		ArticleThemeColorMeasurement(pageLight: page, pageDark: "#000000", inkLight: "#111111", inkDark: "#EEEEEE",
									 linkLight: "#0000CC", linkDark: "#99CCFF",
									 pageWasPaintedLight: true, pageWasPaintedDark: true, hasDarkModeVariant: true)
	}

	private static func fixtureURL(_ name: String) throws -> URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.pathComponents.count > 1 {
			url.deleteLastPathComponent()
			let candidate = url.appendingPathComponent("Tests/NetNewsWire-iOSTests/Fixtures/ThemeColorProbe/\(name).nnwtheme")
			if FileManager.default.fileExists(atPath: candidate.path) {
				return candidate
			}
		}
		throw CocoaError(.fileNoSuchFile)
	}

	private static func settleNotifications() async {
		try? await Task.sleep(for: .milliseconds(50))
	}

	/// A fresh manager over a task-scoped store and stub name storage, with a counter of the
	/// current-theme notifications that manager posts. Never touches the app host's shared store.
	private static func withManager(
		storedName: String?,
		measurer: (@MainActor @Sendable (ArticleTheme) async -> ArticleThemeColorMeasurement?)? = nil,
		body: (ArticleThemesManager, Counter) async throws -> Void
	) async throws {
		let file = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeColors-\(UUID().uuidString).json")
		let themesDir = FileManager.default.temporaryDirectory.appendingPathComponent("Themes-\(UUID().uuidString)", isDirectory: true)
		let storage = StubNameStorage()
		storage.currentThemeName = storedName
		let scopedCore = ThemeColorStoreCore(fileURL: file, bundledLoader: nil)

		let manager = ArticleThemesManager(folderPath: themesDir.path, nameStorage: storage)
		manager.updateThemeNames()
		let notifications = Counter()
		let observer = NotificationCenter.default.addObserver(forName: .CurrentArticleThemeDidChangeNotification,
															  object: manager, queue: .main) { _ in
			notifications.value += 1
		}
		defer {
			NotificationCenter.default.removeObserver(observer)
			try? FileManager.default.removeItem(at: file)
			try? FileManager.default.removeItem(at: themesDir)
		}
		try await ArticleThemeColorStore.$scopedCore.withValue(scopedCore) {
			try await ArticleThemeColorStore.$scopedMeasurer.withValue(measurer) {
				try await body(manager, notifications)
			}
		}
	}

	// MARK: Gate

	@Test func unmeasuredThemeWaitsForItsMeasurement() async throws {
		let gate = MeasurerGate()
		try await Self.withManager(storedName: nil, measurer: { _ in
			await gate.wait()
			return Self.measurement(page: "#ABCDEF")
		}, body: { manager, notifications in
			let before = manager.currentTheme

			manager.currentThemeName = "Duskbloom"
			await Self.settleNotifications()
			#expect(manager.currentTheme == before)
			#expect(notifications.value == 0)

			gate.open()
			await manager.settleTaskForTesting?.value
			#expect(manager.currentTheme.name == "Duskbloom")
			await Self.settleNotifications()
			#expect(notifications.value == 1)
		})
	}

	@Test func measurementFailureStillSwitchesTheTheme() async throws {
		try await Self.withManager(storedName: nil, measurer: { _ in nil }, body: { manager, _ in
			manager.currentThemeName = "Duskbloom"
			await manager.settleTaskForTesting?.value
			#expect(manager.currentTheme.name == "Duskbloom")
		})
	}

	@Test func cachedThemeSwitchesSynchronously() async throws {
		let calls = Counter()
		try await Self.withManager(storedName: nil, measurer: { _ in
			calls.value += 1
			return Self.measurement(page: "#ABCDEF")
		}, body: { manager, _ in
			let duskbloom = try #require(manager.articleThemeWithThemeName("Duskbloom"))
			await ArticleThemeColorStore.ensureMeasured(duskbloom)
			#expect(calls.value == 1)

			manager.currentThemeName = "Duskbloom"
			// No await between the assignment and this check.
			#expect(manager.currentTheme.name == "Duskbloom")
			#expect(calls.value == 1)
		})
	}

	@Test func staleAsyncResultIsDropped() async throws {
		let gate = MeasurerGate()
		try await Self.withManager(storedName: nil, measurer: { _ in
			await gate.wait()
			return Self.measurement(page: "#ABCDEF")
		}, body: { manager, _ in
			let midnight = try #require(manager.articleThemeWithThemeName("Midnight Blue"))
			ArticleThemeColorStore.activeCore.store(Self.measurement(page: "#222222"), forKey: midnight.colorCacheKey)

			manager.currentThemeName = "Duskbloom"            // unmeasured: waits
			let duskbloomTask = manager.settleTaskForTesting
			manager.currentThemeName = "Midnight Blue"       // measured: switches now
			#expect(manager.currentTheme.name == "Midnight Blue")

			gate.open()
			await duskbloomTask?.value
			#expect(manager.currentTheme.name == "Midnight Blue")
		})
	}

	// MARK: Prewarm

	@Test func repeatedPresentedSubitemDidChangeStartsOneMeasurement() async throws {
		let gate = MeasurerGate()
		try await Self.withManager(storedName: nil, measurer: { _ in
			await gate.wait()
			return Self.measurement(page: "#ABCDEF")
		}, body: { manager, _ in
			let name = "GateTest-\(UUID().uuidString)"
			let installed = URL(fileURLWithPath: manager.folderPath).appendingPathComponent("\(name).nnwtheme")
			try FileManager.default.copyItem(at: try Self.fixtureURL("LightOnly"), to: installed)
			defer { try? FileManager.default.removeItem(at: installed) }

			manager.presentedSubitemDidChange(at: installed)
			manager.presentedSubitemDidChange(at: installed.appendingPathComponent("stylesheet.css"))
			manager.presentedSubitemDidChange(at: installed)

			let tasks = manager.prewarmTasksForTesting
			#expect(tasks.count == 1)
			gate.open()
			for task in tasks {
				await task.value
			}
			#expect(gate.calls == 1)
			#expect(manager.prewarmTasksForTesting.isEmpty)
		})
	}

	@Test func changedURLMapsToItsThemeName() {
		let base = URL(fileURLWithPath: "/tmp/Themes")
		#expect(ArticleThemesManager.themeName(forChangedURL: base.appendingPathComponent("Foo.nnwtheme")) == "Foo")
		#expect(ArticleThemesManager.themeName(forChangedURL: base.appendingPathComponent("Foo.nnwtheme/stylesheet.css")) == "Foo")
		#expect(ArticleThemesManager.themeName(forChangedURL: base.appendingPathComponent("notes.txt")) == nil)
	}

	// MARK: Launch

	@Test func startWithColdCacheAssignsScannerColorsThenCorrectsOnce() async throws {
		let gate = MeasurerGate()
		try await Self.withManager(storedName: "Duskbloom", measurer: { _ in
			await gate.wait()
			return Self.measurement(page: "#ABCDEF")
		}, body: { manager, notifications in
			manager.start()
			defer { NSFileCoordinator.removeFilePresenter(manager) }

			// Assigned at once, with scanner colors.
			#expect(manager.currentTheme.name == "Duskbloom")
			#expect(!ArticleThemeColorStore.hasMeasurement(for: manager.currentTheme))
			await Self.settleNotifications()
			#expect(notifications.value == 1)

			gate.open()
			await manager.settleTaskForTesting?.value
			await Self.settleNotifications()
			#expect(ArticleThemeColorStore.hasMeasurement(for: manager.currentTheme))
			#expect(notifications.value == 2)

			// Never again.
			await Self.settleNotifications()
			#expect(notifications.value == 2)
		})
	}

	// MARK: Importer

	@Test func importerLoadsNonSecurityScopedLocalThemeBundle() async throws {
		let fixture = try Self.fixtureURL("LightDark")
		let metadata = try await ArticleThemeImporter.loadValidatedThemeMetadata(from: fixture)
		#expect(metadata.name == "LightDark")
	}

	@Test func importerRejectsThemeNamedAfterBuiltInDefault() async throws {
		let fixture = try Self.fixtureURL("LightDark")
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ImporterTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let reservedURL = tempDir.appendingPathComponent("Default.nnwtheme", isDirectory: true)
		try FileManager.default.copyItem(at: fixture, to: reservedURL)

		await #expect(throws: ArticleThemesManagerError.nameReservedByBuiltInTheme("Default")) {
			_ = try await ArticleThemeImporter.loadValidatedThemeMetadata(from: reservedURL)
		}
	}
}
