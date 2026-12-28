// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import WidgetKit

struct ReadingInsightsEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let insightStyle: ReadingInsightStyle
    let styleOption: WidgetStyleOption
}

struct ReadingInsightsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ReadingInsightsEntry {
        ReadingInsightsEntry(date: Date(), snapshot: .placeholder, insightStyle: .goalAndHeatmap, styleOption: .appDefault)
    }

    func snapshot(for configuration: ReadingInsightsIntent, in context: Context) async -> ReadingInsightsEntry {
        let snap = WidgetSnapshotStore.load() ?? .placeholder
        return ReadingInsightsEntry(
            date: Date(),
            snapshot: snap,
            insightStyle: configuration.insightStyle,
            styleOption: configuration.style
        )
    }

    func timeline(for configuration: ReadingInsightsIntent, in context: Context) async -> Timeline<ReadingInsightsEntry> {
        let now = Date()
        let snap = WidgetSnapshotStore.load() ?? .placeholder
        let entry = ReadingInsightsEntry(
            date: now,
            snapshot: snap,
            insightStyle: configuration.insightStyle,
            styleOption: configuration.style
        )
        let nextRefresh = Self.nextRefreshDate(after: now)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    static func nextRefreshDate(after now: Date, calendar: Calendar = .current) -> Date {
        var candidates: [Date] = [
            calendar.date(byAdding: .hour, value: 4, to: now) ?? now.addingTimeInterval(14_400)
        ]
        if let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            candidates.append(nextMidnight)
        }
        return candidates.min() ?? now.addingTimeInterval(14_400)
    }
}

struct ReadingInsightsWidget: Widget {
    let kind: String = "com.kyrielie.nectar.widgets.reading-insights"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: ReadingInsightsIntent.self,
            provider: ReadingInsightsProvider()
        ) { entry in
            ReadingInsightsWidgetView(entry: entry)
        }
        .configurationDisplayName("Reading Insights")
        .description("Goal progress, reading activity, monthly volume, top fandoms, and pairings.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct ReadingInsightsWidgetView: View {
    let entry: ReadingInsightsEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var palette: WidgetStylePalette {
        let resolved = entry.styleOption.resolved(defaultStyle: entry.snapshot.theme.defaultWidgetStyle)
        return WidgetStylePalette.resolve(
            style: resolved,
            colorScheme: colorScheme,
            renderMode: renderingMode.paletteRenderMode,
            theme: entry.snapshot.theme
        )
    }

    var body: some View {
        Group {
            if family == .systemLarge && (entry.insightStyle == .goalAndHeatmap || entry.insightStyle == .fullDashboard) {
                largeThreeTierDashboard
            } else {
                switch entry.insightStyle {
                case .goalAndHeatmap, .fullDashboard:
                    goalAndHeatmapSection(compact: false)
                case .topFandoms:
                    topFandomsSection(maxItems: 4)
                case .topShips:
                    topShipsSection(maxItems: 4)
                case .monthlyVolume:
                    monthlyVolumeSection(compact: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "nectar://stats"))
        .widgetCanvas(palette)
    }

    private var largeThreeTierDashboard: some View {
        VStack(alignment: .leading, spacing: 7) {
            goalAndHeatmapSection(compact: true)

            Divider().opacity(0.30)

            monthlyVolumeSection(compact: true)
                .frame(height: 58)

            Divider().opacity(0.30)

            topFandomsSection(maxItems: 2)
                .frame(maxWidth: .infinity, alignment: .topLeading)

            Divider().opacity(0.30)

            topShipsSection(maxItems: 2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func goalAndHeatmapSection(compact: Bool) -> some View {
        let today = entry.snapshot.today.resolvedForDate(entry.date, generatedAt: entry.snapshot.generatedAt)
        let isNone = today.goalKind == .none
        let progress = isNone ? 0.0 : today.goalProgress
        let ringSize: CGFloat = compact ? 60 : 66

        let primaryLabel: String
        let targetLabel: String?
        let captionLabel: String
        switch today.goalKind {
        case .none:
            primaryLabel = "Off"
            targetLabel = nil
            captionLabel = "No Goal"
        case .works:
            primaryLabel = "\(today.goalCompleted)"
            targetLabel = "of \(today.goalTarget)"
            captionLabel = "Works Goal"
        case .words:
            primaryLabel = WordCountFormatting.compactGoal(today.goalCompleted)
            targetLabel = "of \(WordCountFormatting.compactGoal(today.goalTarget))"
            captionLabel = "Words Goal"
        }

        return HStack(spacing: 14) {
            VStack(spacing: 5) {
                ZStack {
                    if isNone {
                        Circle()
                            .stroke(
                                Color(widgetHex: palette.progressTrackHex).opacity(palette.progressTrackOpacity),
                                style: StrokeStyle(lineWidth: 6.5, dash: [4, 4])
                            )
                    } else {
                        Circle()
                            .stroke(Color(widgetHex: palette.progressTrackHex).opacity(palette.progressTrackOpacity), lineWidth: 6.5)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(Color(widgetHex: palette.accentHex), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .widgetAccentable()
                    }
                    VStack(spacing: 0) {
                        Text(primaryLabel)
                            .font(.system(size: isNone ? (compact ? 12.5 : 13.5) : (compact ? 14 : 15), weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .foregroundStyle(Color(widgetHex: isNone ? palette.secondaryTextHex : palette.primaryTextHex))
                        if let targetLabel {
                            Text(targetLabel)
                                .font(.system(size: 8.5, design: .monospaced))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(width: ringSize, height: ringSize)

                Text(captionLabel)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
            }

            VStack(alignment: .leading, spacing: 4) {
                heatmapGrid
                heatmapMonthTicks
            }
        }
    }

    private var heatmapWeekCount: Int {
        let count = entry.snapshot.insights.heatmapDays.count / 7
        return count >= 12 ? count : WidgetAppGroup.heatmapWeekCount
    }

    private var heatmapGrid: some View {
        let days = entry.snapshot.insights.heatmapDays
        let weeks = heatmapWeekCount
        return HStack(spacing: 2) {
            ForEach(0..<weeks, id: \.self) { week in
                VStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { day in
                        let idx = week * 7 + day
                        let level = idx < days.count ? days[idx].level : 0
                        let cellOpacity: Double = {
                            switch level {
                            case 1: return 0.30
                            case 2: return 0.55
                            case 3: return 0.78
                            case 4: return 1.0
                            default: return 0.12
                            }
                        }()
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(
                                level > 0
                                    ? Color(widgetHex: palette.accentHex).opacity(cellOpacity)
                                    : Color(widgetHex: palette.progressTrackHex).opacity(0.14)
                            )
                            .aspectRatio(1, contentMode: .fit)
                            .widgetAccentable(level > 0)
                    }
                }
            }
        }
    }

    private var heatmapMonthTicks: some View {
        let weeks = heatmapWeekCount
        let ticks = WidgetHeatmapLayout.monthTicks(
            for: entry.snapshot.insights.heatmapDays,
            weekCount: weeks
        )
        return GeometryReader { geo in
            let colWidth = geo.size.width / CGFloat(max(1, weeks))
            ZStack(alignment: .leading) {
                ForEach(ticks, id: \.weekIndex) { tick in
                    Text(tick.label)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                        .fixedSize()
                        .offset(x: CGFloat(tick.weekIndex) * colWidth)
                }
            }
        }
        .frame(height: 11)
    }

    private func topFandomsSection(maxItems: Int) -> some View {
        let allFandoms = entry.snapshot.insights.topFandoms
        let fandoms: [WidgetFandomStat] = Array(allFandoms.prefix(maxItems))
        let allFandomWords = allFandoms.reduce(0) { $0 + $1.words }
        let monthlyTotalWords = entry.snapshot.insights.monthlyWords.reduce(0) { $0 + $1.words }
        let total: Int = max(1, max(monthlyTotalWords, allFandomWords))
        let secondaryColor = Color(widgetHex: palette.secondaryTextHex)

        return VStack(alignment: .leading, spacing: 5) {
            Text("TOP FANDOMS")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(secondaryColor)

            if fandoms.isEmpty {
                Text("Read works with fandom tags to see your breakdown.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryColor)
            } else {
                ForEach(fandoms) { fandom in
                    fandomRow(fandom, totalWords: total, secondaryColor: secondaryColor)
                }
            }
        }
    }

    private func fandomRow(_ fandom: WidgetFandomStat, totalWords: Int, secondaryColor: Color) -> some View {
        let fraction = Double(fandom.words) / Double(totalWords)
        let pct = Int((fraction * 100.0).rounded())
        return HStack(spacing: 6) {
            WidgetTagPill(
                item: WidgetStyledTag(label: fandom.name, role: .fandom),
                palette: palette
            )
            Spacer(minLength: 2)
            Text("\(pct)%")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryColor)
        }
    }

    private func topShipsSection(maxItems: Int) -> some View {
        let rels: [WidgetRelationshipStat] = Array(entry.snapshot.insights.topRelationships.prefix(maxItems))
        let secondaryColor = Color(widgetHex: palette.secondaryTextHex)
        return VStack(alignment: .leading, spacing: 5) {
            Text("TOP PAIRINGS")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(secondaryColor)

            if rels.isEmpty {
                Text("No pairing stats recorded yet.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryColor)
            } else {
                ForEach(rels) { rel in
                    shipRow(rel, secondaryColor: secondaryColor)
                }
            }
        }
    }

    private func shipRow(_ rel: WidgetRelationshipStat, secondaryColor: Color) -> some View {
        HStack(spacing: 6) {
            WidgetTagPill(
                item: WidgetStyledTag(label: rel.name, role: .relationship),
                palette: palette
            )
            Spacer(minLength: 2)
            Text(compactPairingMetric(rel))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryColor)
        }
    }

    private func compactPairingMetric(_ rel: WidgetRelationshipStat) -> String {
        if rel.words >= 1_000_000 {
            return String(format: "%.1fM", Double(rel.words) / 1_000_000.0)
        }
        if rel.words >= 1_000 {
            return "\(Int((Double(rel.words) / 1_000.0).rounded()))k"
        }
        if rel.words > 0 {
            return "\(rel.words)"
        }
        return "\(rel.works)w"
    }

    private func monthlyVolumeSection(compact: Bool) -> some View {
        let months = entry.snapshot.insights.monthlyWords
        let maxWords = max(1, months.map(\.words).max() ?? 1)
        return VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            Text("MONTHLY VOLUME")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))

            if months.isEmpty {
                Text("No monthly volume yet.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                GeometryReader { geo in
                    let maxBarHeight = max(20, geo.size.height - 16)
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(months) { month in
                            let ratio = Double(month.words) / Double(maxWords)
                            VStack(spacing: 3) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color(widgetHex: palette.accentHex).opacity(month.words > 0 ? 0.9 : 0.16))
                                    .frame(height: max(4, maxBarHeight * ratio))
                                    .widgetAccentable(month.words > 0)
                                Text(month.label)
                                    .font(.system(size: 8.5, weight: .medium))
                                    .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}
