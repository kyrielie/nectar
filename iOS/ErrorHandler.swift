//
//  ErrorHandler.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 5/26/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
import os
import RSCore
import ErrorLog

struct ErrorHandler: Sendable {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ErrorHandler")

	@Sendable public static func present(_ viewController: UIViewController) -> @Sendable (Error) -> Void {
		return { [weak viewController] error in
			log(error)
			Task { @MainActor in
				if UIApplication.shared.applicationState == .active {
					viewController?.presentError(error)
				}
			}
		}
	}

	@Sendable nonisolated public static func log(_ error: Error) {
		log(error, sourceName: "App", sourceID: .app, operation: "")
	}

	@Sendable nonisolated public static func log(
		_ error: Error,
		sourceName: String,
		sourceID: ErrorLogSourceID,
		operation: String,
		fileName: String = #fileID,
		functionName: String = #function,
		lineNumber: Int = #line
	) {
		guard !ErrorLogNotification.isCancellation(error) else { return }
		logger.error("\(sourceName, privacy: .public) [\(operation, privacy: .public)]: \(error.localizedDescription, privacy: .public)")
		ErrorLogNotification.post(
			sourceName: sourceName,
			sourceID: sourceID,
			operation: operation,
			error: error,
			fileName: fileName,
			functionName: functionName,
			lineNumber: lineNumber
		)
	}
}
