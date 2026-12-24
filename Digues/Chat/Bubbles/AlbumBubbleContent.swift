import Chatmail
import SwiftUI

/// Photos and videos sent together, as one mosaic in one bubble: header above, the last message's caption below.
struct AlbumBubbleContent<Header: View, Footer: View>: View {
    let messages: [ChatMessage]
    let maxWidth: CGFloat
    /// The whole mosaic's clip; each tile takes the corners (and tail) it touches.
    let clip: MediaClipShape
    let showsHeader: Bool
    let showsFooter: Bool
    let status: MessageDeliveryStatus?
    var showsTimestamp = true
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer
    @Environment(\.hairline) private var hairline
    @Environment(RowEntrance.self) private var entrance: RowEntrance?

    var body: some View {
        let tiles = MediaSizing.albumTiles(for: messages, maxWidth: maxWidth)
        let size = tiles.reduce(CGRect.null) { $0.union($1.frame) }.size
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                header.padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
            }
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(messages, tiles)), id: \.0.id) { message, tile in
                    let isLast = message.id == messages.last?.id
                    MediaBubbleContent(
                        message: message, maxWidth: maxWidth, clip: clip(for: tile.edges), showsHeader: false,
                        showsFooter: false, status: isLast ? status : nil, tileSize: tile.frame.size,
                        showsTimestamp: isLast && !showsFooter && showsTimestamp
                    ) {
                        EmptyView()
                    } footer: {
                        EmptyView()
                    }
                    .background(AlbumTileMarker(messageId: message.id))
                    .opacity(entrance?.hiddenAlbumTiles.contains(message.id) == true ? 0 : 1)
                    .offset(x: tile.frame.minX, y: tile.frame.minY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            if showsFooter {
                footer
                    .padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
                    .padding(.top, DiguesMetrics.Bubble.textTopInset + hairline)
                    .padding(.bottom, DiguesMetrics.Bubble.textBottomInset - hairline - DiguesMetrics.Bubble.mediaInset)
            }
        }
        .frame(width: size.width)
    }

    /// Outer corners follow the bubble; corners between tiles stay nearly square.
    private func clip(for edges: MosaicLayout.Edges) -> MediaClipShape {
        let inner: CGFloat = 4
        let r = clip.radii
        let radii = RectangleCornerRadii(
            topLeading: edges.contains([.top, .left]) ? r.topLeading : inner,
            bottomLeading: edges.contains([.bottom, .left]) ? r.bottomLeading : inner,
            bottomTrailing: edges.contains([.bottom, .right]) ? r.bottomTrailing : inner,
            topTrailing: edges.contains([.top, .right]) ? r.topTrailing : inner)
        let tail: HorizontalEdge? =
            switch clip.tail {
            case .leading: edges.contains([.bottom, .left]) ? .leading : nil
            case .trailing: edges.contains([.bottom, .right]) ? .trailing : nil
            case nil: nil
            }
        return MediaClipShape(radii: radii, tail: tail)
    }

}

/// Marks one album tile so a long press acts on the picture under the finger, and a sent picture flies to it.
struct AlbumTileMarker: UIViewRepresentable {
    let messageId: Int

    final class Marker: UIView {
        var messageId = 0
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) { marker.messageId = messageId }
}
