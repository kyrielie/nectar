//
//  NectarWidgetsBundle.swift
//  NectarWidgets
//

import SwiftUI
import WidgetKit

@main
struct NectarWidgetsBundle: WidgetBundle {
	var body: some Widget {
		CurrentlyReadingWidget()
		RandomBookWidget()
		DailyReadingWidget()
		ReadingInsightsWidget()
		PlainSentenceWidget()
		ReadLaterWidget()
		RandomTagWidget()
	}
}
