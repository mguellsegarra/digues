import Chatmail
import SwiftUI

/// Native inline poll bubble rendered inside the chat history for Digues Poll webxdc messages.
struct PollBubbleRow<Meta: View>: View {
    let message: ChatMessage
    let info: WebxdcInfo
    let state: PollState
    let maxWidth: CGFloat
    let showsMeta: Bool
    @ViewBuilder let meta: Meta

    /// Preferred minimum width, clamped to the bubble's content width so narrow columns never overflow the bubble.
    static func minimumWidth(for maxWidth: CGFloat) -> CGFloat { min(260, max(0, maxWidth)) }

    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions
    @State private var selectedMulti: Set<String> = []
    @State private var showsResults = false
    @State private var showsExplanation = false

    private var percentColumnWidth: CGFloat { 44 }
    private var optionControlSize: CGFloat { 22 }
    private var columnSpacing: CGFloat { 10 }

    private var isOutgoing: Bool { message.isOutgoing }
    private var primaryText: Color { isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText }
    private var secondaryText: Color { isOutgoing ? theme.bubbles.outgoingSecondaryText : theme.bubbles.incomingSecondaryText }
    private var accent: Color { isOutgoing ? theme.bubbles.outgoingAccentControl : theme.bubbles.incomingAccentText }
    /// White controls (e.g. colored outgoing bubbles) keep the bubble color inside cut-out glyphs.
    private var accentGlyph: Color { accent == Color(hex: 0xFFFFFF) ? theme.bubbles.outgoingFill : .white }
    private var dividerColor: Color { secondaryText.opacity(0.24) }

    private var voterId: String {
        PollStore.shared.voterId(
            for: state, accountId: actions.accountId, messageId: message.id, selfAddr: info.selfAddr)
    }

    private var mySelection: [String]? { state.mySelection(voterId: voterId) }
    private var showsResultsView: Bool { state.showsResults(voterId: voterId) }

    private var kindLabel: LocalizedStringKey {
        if state.isClosed { return "Final Results" }
        if state.isQuiz { return "Quiz" }
        if state.allowsMultipleAnswers {
            return state.isAnonymous ? "Anonymous Poll · Multiple" : "Public Poll · Multiple"
        }
        return state.isAnonymous ? "Anonymous Poll" : "Public Poll"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: state.question)
                .font(DiguesTypography.messageBold())
                .foregroundStyle(primaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(kindLabel)
                    .font(DiguesFont(size: 13))
                    .foregroundStyle(secondaryText)
                Spacer(minLength: 0)
                if showsResultsView, state.isQuiz, !state.explanation.isEmpty {
                    Button {
                        showsExplanation = true
                    } label: {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show explanation")
                }
            }
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(state.options.enumerated()), id: \.element.id) { index, option in
                    if showsResultsView {
                        resultRow(option)
                    } else {
                        votingRow(option)
                    }
                    if index < state.options.count - 1 {
                        Rectangle()
                            .fill(dividerColor)
                            .frame(height: 0.5)
                            .padding(
                                .leading,
                                (showsResultsView ? percentColumnWidth : optionControlSize) + columnSpacing)
                    }
                }
            }
            .padding(.top, 10)

            if !showsResultsView, state.allowsMultipleAnswers {
                Button {
                    submitVote(Array(selectedMulti))
                } label: {
                    Text("Vote")
                        .font(DiguesFont(size: 15, weight: .semibold))
                        .foregroundStyle(selectedMulti.isEmpty ? secondaryText : accent)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .overlay(alignment: .top) {
                            Rectangle().fill(dividerColor).frame(height: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .disabled(selectedMulti.isEmpty)
                .padding(.top, 6)
            }

            if showsResultsView, !state.isAnonymous, state.totalVoters > 0 {
                Button {
                    showsResults = true
                } label: {
                    Text("View Results")
                        .font(DiguesFont(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .overlay(alignment: .top) {
                            Rectangle().fill(dividerColor).frame(height: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }

            footer
                .padding(.top, 6)
        }
        .padding(.horizontal, 5)
        .frame(minWidth: Self.minimumWidth(for: maxWidth))
        .sheet(isPresented: $showsResults) {
            PollResultsSheet(state: state)
        }
        .alert("Explanation", isPresented: $showsExplanation) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: state.explanation)
        }
    }

    private func votingRow(_ option: PollOption) -> some View {
        let picked = selectedMulti.contains(option.id)
        let cornerRadius: CGFloat = state.allowsMultipleAnswers ? 6 : optionControlSize / 2
        return Button {
            if state.allowsMultipleAnswers {
                if picked { selectedMulti.remove(option.id) } else { selectedMulti.insert(option.id) }
            } else {
                submitVote([option.id])
            }
        } label: {
            HStack(spacing: columnSpacing) {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(picked ? accent : secondaryText.opacity(0.6), lineWidth: 1.5)
                        .frame(width: optionControlSize, height: optionControlSize)
                    if picked {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(accent)
                            .frame(width: optionControlSize, height: optionControlSize)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accentGlyph)
                    }
                }
                Text(verbatim: option.text)
                    .font(DiguesTypography.messageBody())
                    .foregroundStyle(primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
    }

    private func resultRow(_ option: PollOption) -> some View {
        let pct = state.percentage(for: option.id)
        let chosen = mySelection?.contains(option.id) == true
        let isCorrect = state.isQuiz && option.id == state.correctOptionId
        let isWrong = state.isQuiz && chosen && !isCorrect

        let barColor: Color =
            isCorrect
            ? Color.green
            : isWrong
                ? Color.red
                : chosen ? accent : accent.opacity(0.45)
        let trackColor: Color =
            isCorrect
            ? Color.green.opacity(0.2)
            : isWrong
                ? Color.red.opacity(0.2)
                : accent.opacity(0.18)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: columnSpacing) {
                Text("\(pct)%")
                    .font(DiguesFont(size: 14, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(primaryText)
                    .frame(width: percentColumnWidth, alignment: .trailing)
                Text(verbatim: option.text)
                    .font(DiguesTypography.messageBody())
                    .foregroundStyle(primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: columnSpacing) {
                HStack {
                    Spacer(minLength: 0)
                    if isCorrect {
                        badge(systemName: "checkmark", fill: Color.green, glyph: .white)
                    } else if isWrong {
                        badge(systemName: "xmark", fill: Color.red, glyph: .white)
                    } else if chosen {
                        badge(systemName: "checkmark", fill: accent, glyph: accentGlyph)
                    }
                }
                .frame(width: percentColumnWidth)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(trackColor)
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(pct > 0 ? 6 : 0, proxy.size.width * CGFloat(pct) / 100.0))
                            .animation(.easeOut(duration: 0.25), value: pct)
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(.vertical, 10)
    }

    private func badge(systemName: String, fill: Color, glyph: Color) -> some View {
        ZStack {
            Circle().fill(fill).frame(width: 17, height: 17)
            Image(systemName: systemName)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(glyph)
        }
    }

    private var footer: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                if !state.isAnonymous, !state.allVoters.isEmpty {
                    HStack(spacing: -5) {
                        ForEach(Array(state.allVoters.prefix(3).enumerated()), id: \.element.id) { index, voter in
                            Text(verbatim: String(voter.name.prefix(1)).uppercased())
                                .font(DiguesSystemFont.font(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(avatarColor(index: index), in: Circle())
                                .overlay(
                                    Circle().stroke(
                                        isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill,
                                        lineWidth: 1.5))
                        }
                    }
                }
                Text(countLabel)
                    .font(DiguesFont(size: 13))
                    .foregroundStyle(secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .overlay(alignment: .top) {
                Rectangle().fill(dividerColor).frame(height: 0.5)
            }

            if showsMeta {
                meta.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var countLabel: LocalizedStringKey {
        let count = state.totalVoters
        if state.isQuiz {
            if count == 0 { return "No answers" }
            if count == 1 { return "1 answer" }
            return "\(count) answers"
        }
        if count == 0 { return "No votes" }
        if count == 1 { return "1 vote" }
        return "\(count) votes"
    }

    private func avatarColor(index: Int) -> Color {
        let palette = theme.bubbles.groupAuthorPalette
        guard !palette.isEmpty else { return accent }
        return palette[index % palette.count]
    }

    private func submitVote(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        if state.isQuiz, let correct = state.correctOptionId, ids.first == correct {
            DiguesHaptics.success()
        } else {
            DiguesHaptics.tap()
        }
        let selfName = actions.selfName() ?? info.selfAddr
        selectedMulti.removeAll()
        Task {
            await PollStore.shared.vote(
                accountId: actions.accountId, messageId: message.id, optionIds: ids,
                selfAddr: info.selfAddr, selfName: selfName)
        }
    }
}
