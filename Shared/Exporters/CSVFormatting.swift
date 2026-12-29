//
//  CSVFormatting.swift
//  NetNewsWire
//
//  Field-escaping and row-joining rules shared by every CSV exporter in
//  this codebase. Pulled out of ArticleCSVExporter (whose escapedCSVField/
//  rowString were private static, and so couldn't be called from a second
//  exporter as-is) rather than letting AnnotationCSVExporter hand-roll its
//  own copy of the same escaping logic. ArticleCSVExporterTests already
//  covers these rules directly.
//

import Foundation

enum CSVFormatting {

	static func rowString(for columns: [String]) -> String {
		return columns.map(escapedField).joined(separator: ",")
	}

	static func escapedField(_ field: String) -> String {
		let neutralized: String
		if let first = field.first, first == "=" || first == "+" || first == "-" || first == "@" || first == "\t" || first == "\r" || first == "\n" {
			neutralized = "'" + field
		} else {
			neutralized = field
		}
		guard neutralized.contains(",") || neutralized.contains("\"") || neutralized.contains("\n") || neutralized.contains("\r") else {
			return neutralized
		}
		return "\"\(neutralized.replacingOccurrences(of: "\"", with: "\"\""))\""
	}
}
