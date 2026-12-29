//
//  ArticleThemeDownloader.swift
//  ArticleThemeDownloader
//
//  Created by Stuart Breckenridge on 20/09/2021.
//  Copyright © 2021 Ranchero Software. All rights reserved.
//

import Foundation
import ZIPFoundation

public final class ArticleThemeDownloader: Sendable {
	public static let shared = ArticleThemeDownloader()

	public enum ArticleThemeDownloaderError: LocalizedError, Equatable {
		case noThemeFile
		case unsupportedURLScheme
		case tooLarge
		case invalidArchive(String)
		case badResponse(Int)

		public var errorDescription: String? {
			switch self {
			case .noThemeFile:
				return "There is no NetNewsWire theme available."
			case .unsupportedURLScheme:
				return "Themes can only be downloaded from public https addresses."
			case .tooLarge:
				return "The theme is too large to install."
			case .invalidArchive(let reason):
				return "The theme can't be installed. \(reason)"
			case .badResponse(let status):
				return "The server could not provide the theme (HTTP status \(status))."
			}
		}
	}

	/// Throws unless `url` uses `https` and targets a non-local, non-private host.
	public static func validateDownloadURL(_ url: URL) throws {
		guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
			throw ArticleThemeDownloaderError.unsupportedURLScheme
		}
		guard let host = url.host?.lowercased(), !host.isEmpty else {
			throw ArticleThemeDownloaderError.unsupportedURLScheme
		}
		if isDisallowedDownloadHost(host) {
			throw ArticleThemeDownloaderError.unsupportedURLScheme
		}
	}

	private static func isDisallowedDownloadHost(_ rawHost: String) -> Bool {
		let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
		if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
			return true
		}
		let ipv4Parts = host.split(separator: ".").compactMap { Int($0) }
		if ipv4Parts.count == 4, ipv4Parts.allSatisfy({ (0...255).contains($0) }) {
			let a = ipv4Parts[0], b = ipv4Parts[1]
			if a == 0 || a == 10 || a == 127 { return true }
			if a == 169 && b == 254 { return true }
			if a == 172 && (16...31).contains(b) { return true }
			if a == 192 && b == 168 { return true }
		}
		if host == "::1" || host == "::" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
			return true
		}
		return false
	}

	/// Downloads a theme archive with streaming size enforcement and redirect URL validation,
	/// calling `completion` with the moved `.zip` URL on success.
	public func downloadValidatedTheme(from url: URL, completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
		do {
			try Self.validateDownloadURL(url)
		} catch {
			completion(.failure(error))
			return
		}
		let delegate = ValidatedThemeDownloadDelegate(downloader: self, completion: completion)
		let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
		delegate.session = session
		let task = session.downloadTask(with: URLRequest(url: url))
		task.resume()
	}

	/// Throws unless `response` is an `HTTPURLResponse` with a 2xx status.
	public static func validateDownloadResponse(_ response: URLResponse?) throws {
		guard let http = response as? HTTPURLResponse else {
			throw ArticleThemeDownloaderError.badResponse(0)
		}
		guard (200...299).contains(http.statusCode) else {
			throw ArticleThemeDownloaderError.badResponse(http.statusCode)
		}
	}

	private init() {}

	/// Moves the just-downloaded `.tmp` file to `downloadDirectory`, renaming it to
	/// `.zip`. Callers driven by `URLSessionDownloadTask`'s completion handler must
	/// call this *synchronously* within that handler -- the system deletes the `.tmp`
	/// file as soon as the handler returns, so hopping to another queue/Task first
	/// (even `Task { @MainActor in ... }`) races the deletion and can fail with
	/// "...tmp couldn't be moved... because either the former doesn't exist...".
	/// See `SceneDelegate`'s theme-URL handler.
	/// - Parameter location: The temporary file location handed to the download's
	///   completion handler.
	/// - Returns: The moved file's new location.
	public func moveDownloadedTheme(from location: URL) throws -> URL {
		let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
		if let size = (attributes[.size] as? NSNumber)?.uint64Value, size > ArticleThemeArchiveValidator.maxCompressedSize {
			throw ArticleThemeDownloaderError.tooLarge
		}
		createDownloadDirectoryIfRequired()
		return try moveTheme(from: location)
	}

	/// Unzips an already-moved theme archive and posts `.didEndDownloadingTheme`.
	/// Safe to call from anywhere (main actor or otherwise) since it does not
	/// touch the ephemeral download temp file -- see `moveDownloadedTheme(from:)`.
	/// - Parameter location: The moved `.zip` file's location, as returned by
	///   `moveDownloadedTheme(from:)`.
	public func finishImportingTheme(at location: URL) throws {
		let unzippedFileLocation = try unzipFile(at: location)
		Task { @MainActor in
			NotificationCenter.default.post(name: .didEndDownloadingTheme, object: nil, userInfo: ["url": unzippedFileLocation])
		}
	}

	/// Creates `Application Support/NetNewsWire/Downloads` if needed.
	private func createDownloadDirectoryIfRequired() {
		try? FileManager.default.createDirectory(at: downloadDirectory(), withIntermediateDirectories: true, attributes: nil)
	}

	/// Moves the downloaded `.tmp` file to the `downloadDirectory` and renames it a `.zip`
	/// - Parameter location: The temporary file location.
	/// - Returns: Destination `URL`.
	private func moveTheme(from location: URL) throws -> URL {
		var tmpFileName = location.lastPathComponent
		tmpFileName = tmpFileName.replacingOccurrences(of: ".tmp", with: ".zip")
		let fileUrl = downloadDirectory().appendingPathComponent("\(tmpFileName)")
		try FileManager.default.moveItem(at: location, to: fileUrl)
		return fileUrl
	}

	/// Unzips a downloaded archive into a fresh directory under `Downloads` and
	/// deletes the zip afterwards, on success or failure.
	/// - Parameter location: Location of the zip archive.
	/// - Returns: The enclosed `.nnwtheme` folder.
	private func unzipFile(at location: URL) throws -> URL {
		defer {
			try? FileManager.default.removeItem(at: location)
		}
		let destination = downloadDirectory().appendingPathComponent(UUID().uuidString, isDirectory: true)
		return try unzipTheme(at: location, to: destination)
	}

	/// Validates, then unzips the archive into `destination`.
	///
	/// The central directory is checked before any byte is written. After extraction the
	/// chosen bundle folder is checked again with `lstat` and rebuilt with only the files
	/// the app uses (`Info.plist`, `template.html`, `stylesheet.css`, `LICENSE*`,
	/// `NOTICE*`). Extra files, subfolders, wrapper folders and other bundles in the
	/// archive are dropped, not rejected. `destination` ends up holding just the clean
	/// bundle folder, and is deleted on failure. The zip itself is left for the caller
	/// to delete.
	/// - Parameters:
	///   - zipURL: Location of the zip archive.
	///   - destination: A directory that does not exist yet.
	/// - Returns: The `.nnwtheme` folder inside `destination`.
	public func unzipTheme(at zipURL: URL, to destination: URL) throws -> URL {
		let fileManager = FileManager.default
		do {
			let validated = try ArticleThemeArchiveValidator.validate(zipURL: zipURL)
			try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

			try Self.extractArchiveBounded(at: zipURL, to: destination, maxExpandedBytes: ArticleThemeArchiveValidator.maxExpandedSize)

			let extractedBundle = destination.appendingPathComponent(validated.bundlePath, isDirectory: true)
			try ArticleThemeBundleValidator.validate(directory: extractedBundle)

			// Rebuild into a uniquely named staging folder so nothing in the archive can
			// collide with it, then clear the extraction and move the clean bundle in.
			// The folder suffix is normalized to `.nnwtheme`, which is what the themes
			// manager lists.
			let suffix = ArticleTheme.nnwThemeSuffix
			let installName = String(validated.bundleName.dropLast(suffix.count)) + suffix
			let staging = destination.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
			let stagedBundle = staging.appendingPathComponent(installName, isDirectory: true)
			try ArticleThemeBundleValidator.copyInstallableFiles(from: extractedBundle, to: stagedBundle)

			for name in try fileManager.contentsOfDirectory(atPath: destination.path) where name != staging.lastPathComponent {
				try? fileManager.removeItem(at: destination.appendingPathComponent(name))
			}
			let bundleURL = destination.appendingPathComponent(installName, isDirectory: true)
			try fileManager.moveItem(at: stagedBundle, to: bundleURL)
			try? fileManager.removeItem(at: staging)
			return bundleURL
		} catch {
			try? fileManager.removeItem(at: destination)
			throw error
		}
	}

	static func extractArchiveBounded(at zipURL: URL, to destination: URL, maxExpandedBytes: UInt64) throws {
		let archive: Archive
		do {
			archive = try Archive(url: zipURL, accessMode: .read)
		} catch {
			throw ArticleThemeDownloaderError.invalidArchive("The archive could not be extracted.")
		}

		let fileManager = FileManager.default
		let canonicalRoot = destination.standardizedFileURL.path
		let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
		var totalWrittenBytes: UInt64 = 0

		for entry in archive {
			guard entry.type != .symlink else {
				throw ArticleThemeDownloaderError.invalidArchive("The archive contains a link or special file.")
			}
			let entryURL = destination.appendingPathComponent(entry.path).standardizedFileURL
			if entry.type == .directory {
				guard entryURL.path == canonicalRoot || entryURL.path.hasPrefix(rootPrefix) else {
					throw ArticleThemeDownloaderError.invalidArchive("The archive contains an unsafe path.")
				}
				try fileManager.createDirectory(at: entryURL, withIntermediateDirectories: true)
				continue
			}
			guard entryURL.path.hasPrefix(rootPrefix) else {
				throw ArticleThemeDownloaderError.invalidArchive("The archive contains an unsafe path.")
			}
			try fileManager.createDirectory(at: entryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			guard fileManager.createFile(atPath: entryURL.path, contents: nil) else {
				throw ArticleThemeDownloaderError.invalidArchive("The archive could not be extracted.")
			}
			let handle = try FileHandle(forWritingTo: entryURL)
			defer { try? handle.close() }
			do {
				_ = try archive.extract(entry) { chunk in
					let (nextTotal, overflow) = totalWrittenBytes.addingReportingOverflow(UInt64(chunk.count))
					if overflow || nextTotal > maxExpandedBytes {
						throw ArticleThemeDownloaderError.tooLarge
					}
					totalWrittenBytes = nextTotal
					try handle.write(contentsOf: chunk)
				}
			} catch let error as ArticleThemeDownloaderError {
				throw error
			} catch {
				throw ArticleThemeDownloaderError.invalidArchive("The archive could not be extracted.")
			}
		}
	}

	/// The download directory used by the theme downloader: `Application Support/NetNewsWire/Downloads`
	/// - Returns: `URL`
	private func downloadDirectory() -> URL {
		FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.appendingPathComponent("NetNewsWire/Downloads", isDirectory: true)
	}

	/// Removes downloaded theme folders and orphaned archive files from `Application Support/NetNewsWire/Downloads`.
	public func cleanUp() {
		let directory = downloadDirectory()
		guard let filenames = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
			return
		}
		for name in filenames {
			let itemURL = directory.appendingPathComponent(name)
			let ext = itemURL.pathExtension.lowercased()
			do {
				if FileManager.default.isFolder(atPath: itemURL.path) || ext == "zip" || ext == "tmp" {
					try FileManager.default.removeItem(at: itemURL)
				}
			} catch {
				print(error)
			}
		}
	}
}

private final class ValidatedThemeDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
	private let downloader: ArticleThemeDownloader
	private let completion: @Sendable (Result<URL, Error>) -> Void
	private let lock = NSLock()
	private var didFinish = false
	private var terminalError: Error?
	weak var session: URLSession?

	init(downloader: ArticleThemeDownloader, completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
		self.downloader = downloader
		self.completion = completion
	}

	private func finish(_ result: Result<URL, Error>) {
		lock.lock()
		guard !didFinish else {
			lock.unlock()
			return
		}
		didFinish = true
		let currentSession = session
		session = nil
		lock.unlock()
		currentSession?.invalidateAndCancel()
		completion(result)
	}

	private func recordTerminalErrorAndCancel(_ error: Error, task: URLSessionTask) {
		lock.lock()
		if terminalError == nil {
			terminalError = error
		}
		lock.unlock()
		task.cancel()
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
		guard let nextURL = request.url else {
			recordTerminalErrorAndCancel(ArticleThemeDownloader.ArticleThemeDownloaderError.unsupportedURLScheme, task: task)
			completionHandler(nil)
			return
		}
		do {
			try ArticleThemeDownloader.validateDownloadURL(nextURL)
			completionHandler(request)
		} catch {
			recordTerminalErrorAndCancel(error, task: task)
			completionHandler(nil)
		}
	}

	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
		let limit = ArticleThemeArchiveValidator.maxCompressedSize
		if (totalBytesExpectedToWrite > 0 && UInt64(totalBytesExpectedToWrite) > limit)
			|| (totalBytesWritten > 0 && UInt64(totalBytesWritten) > limit) {
			recordTerminalErrorAndCancel(ArticleThemeDownloader.ArticleThemeDownloaderError.tooLarge, task: downloadTask)
		}
	}

	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		do {
			try ArticleThemeDownloader.validateDownloadResponse(downloadTask.response)
			let movedURL = try downloader.moveDownloadedTheme(from: location)
			finish(.success(movedURL))
		} catch {
			finish(.failure(error))
		}
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let error else { return }
		lock.lock()
		let mapped = terminalError ?? error
		lock.unlock()
		finish(.failure(mapped))
	}
}
