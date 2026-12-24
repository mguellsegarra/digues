import SwiftUI

/// Floating or inline chat date separator pill (`22pt` capsule inside optional `34pt` row, spec §3.5).
public struct DatePillView: View {
    @Environment(\.diguesTheme) private var theme

    private let text: String
    private let date: Date?
    private let calendar: Calendar
    private let inRowContainer: Bool
    private let useBlur: Bool
    private let isSticky: Bool

    public init(
        text: String,
        inRowContainer: Bool = false,
        useBlur: Bool = false,
        isSticky: Bool = false
    ) {
        self.text = text
        self.date = nil
        self.calendar = .current
        self.inRowContainer = inRowContainer
        self.useBlur = useBlur
        self.isSticky = isSticky
    }

    public init(
        date: Date,
        calendar: Calendar = .current,
        inRowContainer: Bool = false,
        useBlur: Bool = false,
        isSticky: Bool = false
    ) {
        self.text = Self.formatDate(date, calendar: calendar)
        self.date = date
        self.calendar = calendar
        self.inRowContainer = inRowContainer
        self.useBlur = useBlur
        self.isSticky = isSticky
    }

    public var body: some View {
        let displayText =
            if let date {
                Self.formatModernDate(date, calendar: calendar)
            } else {
                text
            }
        let showsGlass = isSticky || theme.wallpaper.hasWallpaper
        let label = Text(displayText)
            .font(DiguesTypography.datePill)
            .foregroundStyle(showsGlass ? theme.bubbles.pillText : theme.list.secondaryText)
            .lineLimit(1)
            .padding(.horizontal, DiguesMetrics.Pills.datePillHorizontalPadding)
            .frame(minWidth: DiguesMetrics.Pills.datePillHeight, minHeight: DiguesMetrics.Pills.datePillHeight)

        let pill = Group {
            if showsGlass {
                label.diguesGlassPill(.panel)
            } else {
                label
            }
        }

        if inRowContainer {
            pill
                .frame(maxWidth: .infinity)
                .frame(height: DiguesMetrics.Pills.dateRowHeight)
        } else {
            pill
        }
    }

    /// Formats chat dates (`Today`, `Yesterday`, `November 29`, `November 29, 2025`).
    public static func formatDate(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        HistoryItem.dateLabel(date, now: now, calendar: calendar)
    }

    /// Formats Modern-style chat dates (`Today`, `Yesterday`, `Thu, 5 Nov`, `Thu, 5 Nov 2025`).
    public static func formatModernDate(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return String(localized: "Yesterday")
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }
}

// MARK: - Previews

private struct DatePillPreviewContent: View {
    var body: some View {
        ZStack {
            ChatWallpaperView()

            VStack(spacing: 8) {
                DatePillView(text: "Today", inRowContainer: true)
                DatePillView(text: "Yesterday", inRowContainer: true)
                DatePillView(text: "November 29", inRowContainer: true, useBlur: true)
                DatePillView(text: "October 14, 2025", inRowContainer: true)
            }
            .padding()
        }
    }
}

#Preview("Light") {
    DatePillPreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    DatePillPreviewContent()
        .preferredColorScheme(.dark)
}

extension DiguesTheme {
    var datePillInvertedPattern: Bool {
        wallpaper.kind == .meshWithPattern && wallpaper.patternIntensity < 0
    }

    /// dateFillNeedsBlur: busy wallpapers (positive pattern, gradient, photo) blur under the date; solid and
    /// inverted-pattern wallpapers don't.
    var datePillBlurs: Bool { wallpaper.kind != .solid && !datePillInvertedPattern }
}
