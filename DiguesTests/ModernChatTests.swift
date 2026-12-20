import Testing

@testable import Digues

struct ModernChatTests {
    @Test(arguments: BubbleMergePosition.allCases)
    func classicAlwaysShowsInlineTimestamp(position: BubbleMergePosition) {
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: false,
                mergePosition: position,
                isFailed: false,
                isPending: false,
                isEdited: false
            )
        )
    }

    @Test(arguments: BubbleMergePosition.allCases)
    func modernShowsInlineTimestampOnlyOnLastOrStandaloneInBurst(position: BubbleMergePosition) {
        let expected = position == .last || position == .standalone
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: false,
                isPending: false,
                isEdited: false
            ) == expected
        )
    }

    @Test(arguments: [BubbleMergePosition.first, .middle])
    func modernShowsInlineTimestampForFailedPendingOrEditedMessages(position: BubbleMergePosition) {
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: true,
                isPending: false,
                isEdited: false
            )
        )
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: false,
                isPending: true,
                isEdited: false
            )
        )
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: false,
                isPending: false,
                isEdited: true
            )
        )
    }

    @Test
    func modernAppearanceUsesSignalBubbleRadius() {
        var appearance = MessageAppearance(textSize: nil, cornerRadius: 12)
        #expect(appearance.resolvedCornerRadius == 12)

        appearance.modern = true
        #expect(appearance.resolvedCornerRadius == 18)
    }
}
