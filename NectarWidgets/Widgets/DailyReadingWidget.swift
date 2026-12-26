// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import WidgetKit

struct DailyReadingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let styleOption: WidgetStyleOption
}

struct DailyReadingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DailyReadingEntry {
        DailyReadingEntry(date: Date(), snapshot: .placeholder, styleOption: .appDefault)
    }

    func snapshot(for configuration: DailyReadingIntent, in context: Context) async -> DailyReadingEntry {
        let snap = WidgetSnapshotStore.load() ?? .placeholder
        return DailyReadingEntry(date: Date(), snapshot: snap, styleOption: configuration.style)
    }

    func timeline(for configuration: DailyReadingIntent, in context: Context) async -> Timeline<DailyReadingEntry> {
        let now = Date()
        let snap = WidgetSnapshotStore.load() ?? .placeholder
        let entry = DailyReadingEntry(date: now, snapshot: snap, styleOption: configuration.style)
        let resolvedToday = snap.today.resolvedForDate(now, generatedAt: snap.generatedAt)
        let nextRefresh = Self.nextRefreshDate(after: now, today: resolvedToday)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    private static func nextRefreshDate(after now: Date, today: WidgetTodayStats, calendar: Calendar = .current) -> Date {
        var candidates: [Date] = [
            calendar.date(byAdding: .hour, value: 2, to: now) ?? now.addingTimeInterval(7_200)
        ]
        if let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            candidates.append(nextMidnight)
        }
        if let bedtimeEndMinutes = today.bedtimeEndMinutesFromMidnight {
            let startOfToday = calendar.startOfDay(for: now)
            if let todayEnd = calendar.date(byAdding: .minute, value: bedtimeEndMinutes, to: startOfToday) {
                if todayEnd > now {
                    candidates.append(todayEnd)
                } else if let tomorrowEnd = calendar.date(byAdding: .day, value: 1, to: todayEnd) {
                    candidates.append(tomorrowEnd)
                }
            }
        }
        return candidates.min() ?? now.addingTimeInterval(7_200)
    }
}

struct DailyReadingWidget: Widget {
    let kind: String = "com.kyrielie.nectar.widgets.daily-reading"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: DailyReadingIntent.self,
            provider: DailyReadingProvider()
        ) { entry in
            DailyReadingWidgetView(entry: entry)
        }
        .configurationDisplayName("Daily Reading Pulse")
        .description("Track your reading time, words read today, streak, and active goal.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DailyReadingWidgetView: View {
    let entry: DailyReadingEntry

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

    private var today: WidgetTodayStats {
        entry.snapshot.today.resolvedForDate(entry.date, generatedAt: entry.snapshot.generatedAt)
    }

    var body: some View {
        Group {
            if family == .systemSmall {
                smallView
            } else {
                mediumView
            }
        }
        .widgetURL(URL(string: "nectar://stats"))
        .widgetCanvas(palette)
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(palette.style == .ao3 ? "READING LOG" : "TODAY")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color(widgetHex: palette.style == .ao3 ? palette.accentHex : palette.secondaryTextHex))
                Spacer()
                Label("\(today.currentStreakDays)d", systemImage: "flame.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Color(widgetHex: palette.accentHex))
                    .widgetAccentable()
            }

            Spacer(minLength: 0)

            Text(formattedMinutes(today.activeMinutes))
                .font(.system(size: 27, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(Color(widgetHex: palette.primaryTextHex))

            Text("\(WordCountFormatting.compact(today.wordsRead)) words today")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))

            smallReadingTimeFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var smallReadingTimeFooter: some View {
        if let lockout = lockoutBadgeSpec {
            HStack(spacing: 4) {
                Image(systemName: lockout.symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(lockout.shortText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(lockout.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(lockout.tint.opacity(palette.style == .vibrant ? 0.24 : 0.14))
            )
            .padding(.top, 2)
        } else if today.readingTimeEnabled,
                  let limit = today.readingTimeDailyLimitMinutes,
                  let remaining = today.readingTimeRemainingMinutes,
                  limit > 0 {
            let ratio = min(1.0, Double(today.readingTimeUsedMinutes) / Double(limit))
            let barTint = readingTimeBarColor(remainingMinutes: remaining)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(formattedMinutes(remaining)) left")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(barTint)
                    Spacer(minLength: 4)
                    Text(formattedMinutes(limit))
                        .font(.system(size: 9, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                }
                slimReadingTimeBar(progress: ratio, tint: barTint)
            }
            .padding(.top, 2)
        }
    }

    private var mediumView: some View {
        VStack(spacing: 6) {
            HStack {
                Text(palette.style == .ao3 ? "LIBRARY CIRCULATION CARD" : "DAILY PULSE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color(widgetHex: palette.style == .ao3 ? palette.accentHex : palette.secondaryTextHex))
                Spacer()
                if let lockout = lockoutBadgeSpec {
                    HStack(spacing: 3) {
                        Image(systemName: lockout.symbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(lockout.shortText)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(lockout.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(lockout.tint.opacity(palette.style == .vibrant ? 0.24 : 0.14))
                    )
                } else {
                    Text(entry.snapshot.libraryName)
                        .font(.system(size: 10))
                        .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                WidgetWellView(palette: palette, cornerRadius: 8) {
                    todayTile
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                }
                WidgetWellView(palette: palette, cornerRadius: 8) {
                    WidgetOdometerStat(label: "Words", value: WordCountFormatting.compact(today.wordsRead), palette: palette)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                }
                WidgetWellView(palette: palette, cornerRadius: 8) {
                    WidgetOdometerStat(label: "Streak", value: "\(today.currentStreakDays) days", palette: palette)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                }
                WidgetWellView(palette: palette, cornerRadius: 8) {
                    goalTile
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var todayTile: some View {
        VStack(alignment: .leading, spacing: 2) {
            WidgetOdometerStat(label: "Today", value: formattedMinutes(today.activeMinutes), palette: palette)

            if let lockout = lockoutBadgeSpec {
                HStack(spacing: 3) {
                    Image(systemName: lockout.symbol)
                        .font(.system(size: 8.5, weight: .semibold))
                    Text(lockout.tileSubtext)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(lockout.tint)
            } else if today.readingTimeEnabled,
                      let limit = today.readingTimeDailyLimitMinutes,
                      let remaining = today.readingTimeRemainingMinutes,
                      limit > 0 {
                let ratio = min(1.0, Double(today.readingTimeUsedMinutes) / Double(limit))
                let barTint = readingTimeBarColor(remainingMinutes: remaining)
                HStack(spacing: 5) {
                    slimReadingTimeBar(progress: ratio, tint: barTint)
                    Text("\(formattedMinutes(remaining)) left")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(barTint)
                }
            }
        }
    }

    private var goalTile: some View {
        let isNone = today.goalKind == .none
        let progress = isNone ? 0.0 : today.goalProgress
        return HStack(spacing: 8) {
            ZStack {
                if isNone {
                    Circle()
                        .stroke(
                            Color(widgetHex: palette.progressTrackHex).opacity(palette.progressTrackOpacity),
                            style: StrokeStyle(lineWidth: 3.5, dash: [3, 3])
                        )
                } else {
                    Circle()
                        .stroke(Color(widgetHex: palette.progressTrackHex).opacity(palette.progressTrackOpacity), lineWidth: 3.5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Color(widgetHex: palette.accentHex), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(goalTileLabel)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(Color(widgetHex: palette.secondaryTextHex))
                Text(goalTileValue)
                    .font(.system(size: isNone ? 12.5 : 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Color(widgetHex: isNone ? palette.secondaryTextHex : palette.primaryTextHex))
            }
        }
    }

    private var goalTileLabel: String {
        switch today.goalKind {
        case .none: return "Goal"
        case .works: return "Works Goal"
        case .words: return "Words Goal"
        }
    }

    private var goalTileValue: String {
        switch today.goalKind {
        case .none:
            return "No Goal"
        case .works:
            return "\(today.goalCompleted)/\(today.goalTarget)"
        case .words:
            return "\(WordCountFormatting.compactGoal(today.goalCompleted))/\(WordCountFormatting.compactGoal(today.goalTarget))"
        }
    }

    private struct LockoutBadgeSpec {
        let symbol: String
        let shortText: String
        let tileSubtext: String
        let tint: Color
    }

    private var lockoutBadgeSpec: LockoutBadgeSpec? {
        guard today.readingTimeEnabled, today.readingTimeLockout != .none else { return nil }
        let warningColor: Color = palette.style == .vibrant ? Color(widgetHex: "#FDE047") : .orange
        let dangerColor: Color = palette.style == .vibrant ? Color(widgetHex: "#FCA5A5") : .red
        let resumeTime = today.bedtimeEndMinutesFromMidnight.map(Self.formattedTimeFromMidnight)

        switch today.readingTimeLockout {
        case .none:
            return nil
        case .dailyLimit:
            let limitSub = today.readingTimeDailyLimitMinutes.map { "\(formattedMinutes($0)) limit" } ?? "Limit reached"
            return LockoutBadgeSpec(symbol: "clock.fill", shortText: "Limit reached", tileSubtext: limitSub, tint: dangerColor)
        case .bedtime:
            let short = resumeTime.map { "Bedtime \u{00B7} \($0)" } ?? "Bedtime"
            let sub = resumeTime.map { "Until \($0)" } ?? "Bedtime active"
            return LockoutBadgeSpec(symbol: "bed.double.fill", shortText: short, tileSubtext: sub, tint: warningColor)
        case .limitAndBedtime:
            let short = resumeTime.map { "Locked \u{00B7} \($0)" } ?? "Locked"
            return LockoutBadgeSpec(symbol: "bed.double.fill", shortText: short, tileSubtext: "Bedtime & limit", tint: dangerColor)
        case .recurringBreak:
            return LockoutBadgeSpec(symbol: "pause.circle.fill", shortText: "Break active", tileSubtext: "Resumes shortly", tint: warningColor)
        }
    }

    private func readingTimeBarColor(remainingMinutes: Int) -> Color {
        if remainingMinutes <= 15 {
            return palette.style == .vibrant ? Color(widgetHex: "#FDE047") : .orange
        }
        return Color(widgetHex: palette.accentHex)
    }

    private func slimReadingTimeBar(progress: Double, tint: Color) -> some View {
        let clamped = min(1.0, max(0.0, progress))
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(widgetHex: palette.progressTrackHex).opacity(palette.progressTrackOpacity))
                Capsule()
                    .fill(tint)
                    .frame(width: clamped > 0 ? max(3.5, geo.size.width * clamped) : 0)
            }
        }
        .frame(height: 3.5)
    }

    private func formattedMinutes(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let mins = minutes % 60
        return mins == 0 ? "\(hours)h" : "\(hours)h \(mins)m"
    }

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    private static func formattedTimeFromMidnight(_ minutesFromMidnight: Int) -> String {
        let normalized = ((minutesFromMidnight % 1_440) + 1_440) % 1_440
        let comps = DateComponents(hour: normalized / 60, minute: normalized % 60)
        let date = Calendar.current.date(from: comps) ?? Date()
        return shortTimeFormatter.string(from: date)
    }
}
