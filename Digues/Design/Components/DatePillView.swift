import SwiftUI

/// Floating or inline chat date separator pill (`22pt` capsule inside optional `34pt` row, spec §3.5).
public struct DatePillView: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.modernChat) private var modernChat

    private let text: String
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
        self.init(
            text: Self.formatDate(date, calendar: calendar),
            inRowContainer: inRowContainer,
            useBlur: useBlur,
            isSticky: isSticky
        )
    }

    public var body: some View {
        let label = Text(text)
            .font(DiguesTypography.datePill)
            .foregroundStyle(modernChat && !isSticky ? theme.list.secondaryText : theme.bubbles.pillText)
            .lineLimit(1)
            .padding(.horizontal, DiguesMetrics.Pills.datePillHorizontalPadding)
            .frame(minWidth: DiguesMetrics.Pills.datePillHeight, minHeight: DiguesMetrics.Pills.datePillHeight)

        let pill = Group {
            if modernChat && !isSticky {
                label
            } else if modernChat && isSticky {
                label.diguesGlassPill(.panel)
            } else {
                label.background {
                    if invertedPattern {
                        // A 0.2 black fill disappears on the near-black inverted pattern; its video shows a blurred,
                        // slightly lighter capsule there (serviceColor over the blurred wallpaper).
                        Capsule().fill(.ultraThinMaterial)
                    } else if useBlur || blursWallpaper {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().fill(theme.bubbles.datePillBackground))
                    } else {
                        Capsule()
                            .fill(theme.bubbles.datePillBackground)
                    }
                }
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

    private var invertedPattern: Bool { theme.datePillInvertedPattern }

    private var blursWallpaper: Bool { theme.datePillBlurs }

    /// Formats chat dates (`Today`, `Yesterday`, `November 29`, `November 29, 2025`).
    public static func formatDate(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        HistoryItem.dateLabel(date, now: now, calendar: calendar)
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
