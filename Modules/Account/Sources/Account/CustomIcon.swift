//
//  CustomIcon.swift
//  Account
//

import Foundation

public nonisolated enum CustomIcon: Codable, Hashable, Sendable {
	case symbol(name: String, colorHex: String?)
	case emoji(String)
	case ao3Mark

	public func encodedJSONString() -> String? {
		guard let data = try? JSONEncoder().encode(self) else {
			return nil
		}
		return String(data: data, encoding: .utf8)
	}

	public static func decode(fromJSONString json: String?) -> CustomIcon? {
		guard let json, let data = json.data(using: .utf8) else {
			return nil
		}
		return try? JSONDecoder().decode(CustomIcon.self, from: data)
	}
}
