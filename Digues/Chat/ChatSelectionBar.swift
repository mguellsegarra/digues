import Chatmail
import SwiftUI
import UIKit

/// Pure rules for multi-message selection: toggling rows (including albums), ordering, delete scope and bulk copy.
enum MessageSelection {
    static func toggle(_ rowIds: [Int], in selected: inout Set<Int>) {
        guard !rowIds.isEmpty else { return }
        if rowIds.allSatisfy(selected.contains) {
            selected.subtract(rowIds)
        } else {
            selected.formUnion(rowIds)
        }
    }

    static func set(_ rowIds: [Int], selected isSelected: Bool, in selected: inout Set<Int>) {
        guard !rowIds.isEmpty else { return }
        if isSelected {
            selected.formUnion(rowIds)
        } else {
            selected.subtract(rowIds)
        }
    }

    static func orderedMessages(ids: Set<Int>, in messages: [ChatMessage]) -> [ChatMessage] {
        guard !ids.isEmpty else { return [] }
        return messages.filter { ids.contains($0.id) }
    }

    static func canDeleteForAll(_ messages: [ChatMessage]) -> Bool {
        !messages.isEmpty && messages.allSatisfy(\.isOutgoing)
    }

    @MainActor static func copyText(for messages: [ChatMessage], cleansReceivedLinks: Bool) -> String? {
        let parts = messages.compactMap { message -> String? in
            let text = PastedLinkCleaner.cleanedReceived(message, enabled: cleansReceivedLinks) ?? message.text
            return text.isEmpty ? nil : text
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    @MainActor static func shareItems(for messages: [ChatMessage], cleansReceivedLinks: Bool) -> [Any] {
        var items: [Any] = messages.compactMap { message in
            guard let path = message.file, !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        if let text = copyText(for: messages, cleansReceivedLinks: cleansReceivedLinks) {
            items.append(text)
        }
        return items
    }
}

/// Bottom action bar while selecting messages: circular glass buttons across the bar, matching the composer's insets.
struct ChatSelectionBar: View {
    let canDelete: Bool
    let canDeleteForAll: Bool
    let deleteTitle: String
    let canShare: Bool
    let canForward: Bool
    let aboveMinimizedApp: Bool
    let onDeleteForMe: () -> Void
    let onDeleteForAll: () -> Void
    let onShare: () -> Void
    let onForward: () -> Void
    @State private var confirmsDelete = false
    @Environment(\.diguesTheme) private var theme

    private static let buttonSide: CGFloat = 40

    var body: some View {
        let insets = DiguesMetrics.Composer.insets(
            keyboardPresented: false,
            safeBottom: aboveMinimizedApp ? 0 : UIApplication.shared.activeWindow?.safeAreaInsets.bottom ?? 0)
        HStack {
            circleButton(
                systemName: "trash",
                label: String(localized: "Delete"),
                tint: theme.composer.inputText,
                enabled: canDelete,
                action: { confirmsDelete = true }
            )
            .diguesAlert(
                verbatimTitle: deleteTitle,
                isPresented: $confirmsDelete,
                layout: canDeleteForAll ? .vertical : .automatic
            ) {
                if canDeleteForAll {
                    [
                        DiguesAlertAction("Delete for everyone", style: .defaultDestructive, action: onDeleteForAll),
                        DiguesAlertAction("Delete for me", style: .destructive, action: onDeleteForMe),
                        .cancel(),
                    ]
                } else {
                    [
                        .cancel(),
                        DiguesAlertAction("Delete for me", style: .defaultDestructive, action: onDeleteForMe),
                    ]
                }
            }
            Spacer()
            circleButton(
                systemName: "square.and.arrow.up",
                label: String(localized: "Share"),
                tint: theme.composer.inputText,
                enabled: canShare,
                action: onShare)
            Spacer()
            circleButton(
                systemName: "arrowshape.turn.up.right",
                label: String(localized: "Forward"),
                tint: theme.composer.inputText,
                enabled: canForward,
                action: onForward)
        }
        .buttonStyle(.pressDim)
        .padding(.horizontal, max(insets.horizontal, 16))
        .padding(.bottom, insets.bottom)
    }

    private func circleButton(
        systemName: String, label: String, tint: Color, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .opacity(enabled ? 1 : 0.4)
                .frame(width: Self.buttonSide, height: Self.buttonSide)
                .diguesGlassCircle(.panel, interactive: enabled)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}
