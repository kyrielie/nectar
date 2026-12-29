//
//  AO3LightweightMetadataFetcher.swift
//  AO3Kit
//
//  Opt-in, foreground Page-1 metadata fetch for Smart Add triage.
//  Never requests `view_full_work=true` and never writes to ArticlesDatabase.
//

import Foundation
import RSWeb

public enum AO3LightweightMetadataFetcher {

	/// Page 1 only (`fullWork: false`). Never `view_full_work`, never touches ArticlesDatabase.
	@concurrent
	public static func fetchWorkMetadata(workID: String) async -> Result<AO3LightweightMetadata, AO3FetchFailure> {
		guard let url = AO3Link.workURL(id: workID, fullWork: false, adultView: true) else {
			return .failure(.unrecognizedPage)
		}

		if let resume = await AO3RateLimit.resumeDate(for: url) {
			return .failure(.rateLimited(until: resume))
		}

		switch await AO3HTMLTransport.fetchAuthenticatedIfSignedIn(url: url) {
		case .notSignedIn:
			break
		case .failed(let message):
			if !NetworkMonitor.shared.isConnected {
				return .failure(.network(message))
			}
		case .rateLimited(let until):
			return .failure(.rateLimited(until: until))
		case .cancelled(let message):
			return .failure(.network(message))
		case .response(let data, let statusCode):
			let classified = AO3WorkPageClassifier.classifyLightweight(data: data, statusCode: statusCode)
			switch classified {
			case .success:
				return classified
			case .failure(.registrationRequired):
				AO3SessionStore.endSession(reason: .rejectedByAO3)
				return .failure(.sessionEnded)
			case .failure(let failure):
				switch failure {
				case .rateLimited, .challenge, .serviceUnavailable, .hiddenUntilRevealed, .permissionDenied, .adultGate, .workMissing:
					return .failure(failure)
				default:
					break
				}
			}
		}

		switch await AO3HTMLTransport.fetchGuest(url: url) {
		case .rateLimited(let until):
			return .failure(.rateLimited(until: until))
		case .networkError(let message):
			return .failure(.network(message))
		case .response(let data, let statusCode):
			return AO3WorkPageClassifier.classifyLightweight(data: data, statusCode: statusCode)
		}
	}
}
