import AppKit

/// Thin scroll bars that show only while scrolling, whatever the system's scroll bar setting.
/// AppKit resets the style when the preference changes (a mouse is connected), so the property itself is pinned.
final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
}
