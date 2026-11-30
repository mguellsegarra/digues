import SwiftUI

enum RootTab: Int, CaseIterable, Identifiable {
    case contacts, chats, settings
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .contacts: "Contacts"
        case .chats: "Chats"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .contacts: "person.crop.circle.fill"
        case .chats: "bubble.left.and.bubble.right.fill"
        case .settings: "gearshape.fill"
        }
    }
}

/// What every tab root needs to draw the shared tab bar.
struct RootTabBarState {
    var selection: Binding<RootTab>
    var chatsBadge = 0
}

extension EnvironmentValues {
    @Entry var rootTabBar: RootTabBarState?
}

extension View {
    /// The tab bar is part of each tab's root screen, not a window-level bar:
    /// pushing a chat slides it away with the list (30% parallax, dimmed) and the pop, including an interactive
    /// or cancelled swipe-back, brings it back in the same frame. Put this on the root view of each tab's stack.
    /// SwiftUI's TabView can't do that: it ignores `hidesBottomBarWhenPushed` and `.toolbar(.hidden, for: .tabBar)`
    /// hides at push start and shows only after the pop ends.
    func rootTabBar() -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) { RootTabBarSlot() }
    }
}

struct RootTabBarSlot: View {
    @Environment(\.rootTabBar) private var state

    var body: some View {
        if let state { RootTabBar(selection: state.selection, chatsBadge: state.chatsBadge) }
    }
}

/// Floating glass capsule: 62pt tall, 21pt side margins, 21pt above the screen bottom on Face ID iPhones
/// (max(21, safeArea.bottom - 13)), equal-width 54pt items with a sliding selection pill.
struct RootTabBar: View {
    @Binding var selection: RootTab
    var chatsBadge = 0
    @Environment(\.diguesTheme) private var theme
    /// Finger x while dragging across the bar (the Liquid Lens): the pill follows it, release snaps to a tab.
    @State private var dragX: CGFloat?

    /// The safe area reserves 34pt under the bar; the bar floats ~17pt above the screen edge (measured).
    static let bottomOverlap: CGFloat = -17
    private typealias M = DiguesMetrics.TabBar
    private static let inset = M.innerVerticalInset

    var body: some View {
        GeometryReader { proxy in
            let itemWidth = (proxy.size.width - Self.inset * 2) / CGFloat(RootTab.allCases.count)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(theme.isDark ? Color.black.opacity(0.42) : Color.black.opacity(0.06))
                    .frame(width: itemWidth, height: M.itemHeight)
                    .scaleEffect(dragX == nil ? 1 : 1.08)
                    .offset(x: Self.inset + pillOffset(itemWidth: itemWidth))
                HStack(spacing: 0) {
                    ForEach(RootTab.allCases) { tab in
                        item(tab).frame(width: itemWidth, height: M.itemHeight)
                    }
                }
                .padding(.horizontal, Self.inset)
            }
            .frame(height: M.height)
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragX != nil || abs(value.translation.width) > 6 {
                        withAnimation(DiguesMotion.interactiveTracking) { dragX = value.location.x }
                    }
                }
                .onEnded { value in
                    let index = Int((value.location.x - Self.inset) / itemWidth)
                    let tab = RootTab(rawValue: min(max(index, 0), RootTab.allCases.count - 1)) ?? selection
                    if tab != selection { DiguesHaptics.tap() }
                    withAnimation(DiguesMotion.tabLiquidLens) {
                        selection = tab
                        dragX = nil
                    }
                })
            .diguesGlassPill(.panel)
        }
        .frame(height: M.height)
        .padding(.horizontal, M.sideMargin)
        .padding(.bottom, Self.bottomOverlap)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func pillOffset(itemWidth: CGFloat) -> CGFloat {
        let index = CGFloat(selection.rawValue)
        guard let dragX else { return index * itemWidth }
        let maxOffset = itemWidth * CGFloat(RootTab.allCases.count - 1)
        return min(max(dragX - Self.inset - itemWidth / 2, 0), maxOffset)
    }

    private func item(_ tab: RootTab) -> some View {
        let isSelected = tab == selection
        let color = isSelected ? theme.accent : theme.chrome.navBarPrimaryText
        return VStack(spacing: 0) {
            Image(systemName: tab.systemImage)
                .font(.system(size: 24, weight: .regular))
                .frame(height: 30)
                .overlay(alignment: .topTrailing) {
                    if tab == .chats, chatsBadge > 0 { badge }
                }
            Text(tab.title)
                .font(isSelected ? DiguesTypography.tabLabelSelected : DiguesTypography.tabLabel)
        }
        .foregroundStyle(color)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // One button per tab. `accessibilityElement(children: .ignore)` still left the symbol and the label as
        // separate elements ("Account", "Conversation", "Gear Shape, Filled"); a representation replaces them.
        .accessibilityRepresentation {
            Button(tab.title) { withAnimation(DiguesMotion.tabLiquidLens) { selection = tab } }
                .accessibilityValue(tab == .chats && chatsBadge > 0 ? "\(chatsBadge) unread" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    /// Tab badge: medium 12pt white on red, 2pt/4pt padding, anchored 5pt inside the icon's trailing edge.
    private var badge: some View {
        Text(chatsBadge > 999 ? "999+" : "\(chatsBadge)")
            .font(DiguesTypography.tabBadge)
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .frame(minWidth: 18)
            .background(Capsule().fill(theme.isDark ? Color(hex: 0xFF4245) : Color(hex: 0xFF383C)))
            .fixedSize()
            .offset(x: 12, y: -2)
    }
}
