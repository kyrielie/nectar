//
//  AutomaticBackupCoordinator.swift
//  BackupRestore
//

import Foundation

public enum AutomaticBackupSchedule: String, CaseIterable, Codable, Sendable {
	case daily
	case everyThreeDays
	case weekly

	public var interval: TimeInterval {
		switch self {
		case .daily: return 86_400
		case .everyThreeDays: return 3 * 86_400
		case .weekly: return 7 * 86_400
		}
	}

	public var displayName: String {
		switch self {
		case .daily: return "Daily"
		case .everyThreeDays: return "Every 3 Days"
		case .weekly: return "Weekly"
		}
	}
}

public enum AutomaticBackupRetentionMode: String, CaseIterable, Codable, Sendable {
	case overwriteLatest
	case keepLast5
	case keepLast10
	case timeMachine

	public var displayName: String {
		switch self {
		case .overwriteLatest: return "Overwrite Latest"
		case .keepLast5: return "Keep Last 5"
		case .keepLast10: return "Keep Last 10"
		case .timeMachine: return "Time Machine (7 Daily + 4 Weekly)"
		}
	}
}

public enum AutomaticBackupError: Error, LocalizedError, Sendable, Equatable {
	case insufficientDiskSpace(availableBytes: Int64, requiredBytes: Int64)
	case invalidArchiveHeader
	case folderUnreachable

	public var errorDescription: String? {
		switch self {
		case .insufficientDiskSpace(let available, let required):
			return "Insufficient disk space for automatic backup (\(available) bytes available, \(required) bytes required)."
		case .invalidArchiveHeader:
			return "Automatic backup archive failed zip header validation."
		case .folderUnreachable:
			return "Automatic backup destination folder is unreachable."
		}
	}
}

public enum AutomaticBackupCoordinator {
	public static let rollingFilename = "Nectar-AutoBackup.zip"
	public static let tempFilename = "Nectar-AutoBackup.zip.tmp"
	public static let versionedPrefix = "Nectar-AutoBackup-"

	public static func hasSufficientDiskSpace(at url: URL, estimatedDatabaseSize: Int64) throws -> Bool {
		let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
		guard let available = values.volumeAvailableCapacityForImportantUsage else {
			return true
		}
		let required = estimatedDatabaseSize * 2
		if available < required {
			throw AutomaticBackupError.insufficientDiskSpace(availableBytes: available, requiredBytes: required)
		}
		return true
	}

	public static func validateZipHeader(at url: URL) -> Bool {
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		guard let header = try? handle.read(upToCount: 4), header.count == 4 else { return false }
		// Standard ZIP local file header magic: PK\x03\x04
		return header[0] == 0x50 && header[1] == 0x4B && header[2] == 0x03 && header[3] == 0x04
	}

	public static func destinationFilename(for mode: AutomaticBackupRetentionMode, date: Date = Date()) -> String {
		switch mode {
		case .overwriteLatest:
			return rollingFilename
		case .keepLast5, .keepLast10, .timeMachine:
			let formatter = DateFormatter()
			formatter.calendar = Calendar(identifier: .gregorian)
			formatter.locale = Locale(identifier: "en_US_POSIX")
			formatter.timeZone = TimeZone(secondsFromGMT: 0)
			formatter.dateFormat = "yyyy-MM-dd"
			return "\(versionedPrefix)\(formatter.string(from: date)).zip"
		}
	}

	public static func filesToPrune(
		existingFilenames: [String],
		mode: AutomaticBackupRetentionMode,
		referenceDate: Date = Date()
	) -> [String] {
		let versioned = existingFilenames
			.filter { $0.hasPrefix(versionedPrefix) && $0.hasSuffix(".zip") }
			.sorted(by: >) // Newest date string first

		switch mode {
		case .overwriteLatest:
			return []
		case .keepLast5:
			return Array(versioned.dropFirst(5))
		case .keepLast10:
			return Array(versioned.dropFirst(10))
		case .timeMachine:
			return timeMachineFilesToPrune(sortedDescendingFilenames: versioned, referenceDate: referenceDate)
		}
	}

	private static func timeMachineFilesToPrune(
		sortedDescendingFilenames: [String],
		referenceDate: Date
	) -> [String] {
		let formatter = DateFormatter()
		formatter.calendar = Calendar(identifier: .gregorian)
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		formatter.dateFormat = "yyyy-MM-dd"

		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!

		var keptDaily = 0
		var keptWeeks = Set<DateComponents>()
		var toPrune: [String] = []

		for filename in sortedDescendingFilenames {
			let datePart = filename
				.replacingOccurrences(of: versionedPrefix, with: "")
				.replacingOccurrences(of: ".zip", with: "")
			guard let fileDate = formatter.date(from: datePart) else {
				toPrune.append(filename)
				continue
			}

			if keptDaily < 7 {
				keptDaily += 1
				continue
			}

			let weekKey = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: fileDate)
			if !keptWeeks.contains(weekKey) && keptWeeks.count < 4 {
				keptWeeks.insert(weekKey)
				continue
			}

			toPrune.append(filename)
		}

		return toPrune
	}

	public static func isDue(lastBackupDate: Date?, schedule: AutomaticBackupSchedule, now: Date = Date()) -> Bool {
		guard let lastBackupDate else { return true }
		return now.timeIntervalSince(lastBackupDate) >= schedule.interval
	}
}
