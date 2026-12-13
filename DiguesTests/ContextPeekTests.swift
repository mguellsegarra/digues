import Testing
import UIKit

@testable import Digues

@Suite("Context press and chat peek")
struct ContextPeekTests {
    @Test(
        "Press squeeze scales to (W - 15) / W with 0.7 floor",
        arguments: [
            (width: CGFloat(393), expectedMin: CGFloat(378.0 / 393.0)),
            (width: CGFloat(320), expectedMin: CGFloat(305.0 / 320.0)),
            (width: CGFloat(40), expectedMin: CGFloat(0.7)),
            (width: CGFloat(0), expectedMin: CGFloat(1.0)),
        ])
    func pressScaleMath(width: CGFloat, expectedMin: CGFloat) {
        let minScale = ContextPressTransform.minScale(forWidth: width)
        #expect(abs(minScale - expectedMin) < 0.0001)
        #expect(abs(ContextPressTransform.scale(forProgress: 0, width: width) - 1) < 0.0001)
        #expect(abs(ContextPressTransform.scale(forProgress: 1, width: width) - expectedMin) < 0.0001)
        #expect(abs(ContextPressTransform.scale(forProgress: 0.5, width: width) - (1 + expectedMin) / 2) < 0.0001)
    }

    @Test(
        "Chat peek layout centers preview and right-aligns menu",
        arguments: [
            CGSize(width: 393, height: 852),
            CGSize(width: 430, height: 932),
            CGSize(width: 375, height: 667),
            CGSize(width: 820, height: 1180),
        ])
    func chatPeekGeometry(screen: CGSize) {
        let safe = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let menuSize = CGSize(width: 240, height: 240)
        let layout = ChatPeekLayout.compute(containerSize: screen, safeArea: safe, menuSize: menuSize)

        let expectedWidth = min(screen.width - 24, 400)
        #expect(abs(layout.previewFrame.width - expectedWidth) < 0.5)
        #expect(layout.previewFrame.height <= 460)
        #expect(abs(layout.previewFrame.midX - screen.width / 2) <= 1)

        // Menu is right-aligned 6 pt inside the preview's trailing edge, 7 pt below.
        let expectedMenuMaxX = layout.previewFrame.maxX - 7
        #expect(abs(layout.menuFrame.maxX - expectedMenuMaxX) <= 1)
        #expect(abs(layout.menuFrame.minY - (layout.previewFrame.maxY + 7)) < 0.5)
        #expect(layout.menuFrame.maxY <= screen.height - safe.bottom)
        #expect(layout.previewFrame.minY >= safe.top + 8)
    }

    @Test("Gestures inside the pressed view wait for the context press; scrolls and siblings don't")
    @MainActor func contentGesturesWaitForThePress() {
        let list = UIView()
        let cell = UIView()
        list.addSubview(cell)
        let press = ContextGesture()
        list.addGestureRecognizer(press)
        let cellTap = UITapGestureRecognizer()
        cell.addGestureRecognizer(cellTap)
        let cellPan = UIPanGestureRecognizer()
        cell.addGestureRecognizer(cellPan)
        let listTap = UITapGestureRecognizer()
        list.addGestureRecognizer(listTap)

        #expect(press.shouldBeRequiredToFail(by: cellTap))
        #expect(!press.shouldBeRequiredToFail(by: cellPan))
        #expect(!press.shouldBeRequiredToFail(by: listTap))
    }

    @Test("UIMenu maps actions, destructive, selected, and submenus")
    @MainActor
    func menuMapping() {
        let folder = UIAction(title: "Work", state: .on) { _ in }
        let submenu = UIMenu(title: "Add to Folder", children: [folder])
        let pin = UIAction(title: "Pin") { _ in }
        let delete = UIAction(title: "Delete", attributes: .destructive) { _ in }
        let items = ContextCardItem.items(from: UIMenu(children: [submenu, pin, delete]))

        #expect(items.count == 3)
        if case .submenu(let sub) = items[0] {
            #expect(sub.title == "Add to Folder")
            #expect(sub.children.count == 1)
            if case .action(let child) = sub.children[0] {
                #expect(child.isSelected)
            } else {
                Issue.record("Expected folder child action")
            }
        } else {
            Issue.record("Expected submenu at index 0")
        }
        if case .action(let del) = items[2] {
            #expect(del.isDestructive)
        } else {
            Issue.record("Expected destructive action at index 2")
        }
    }

    @Test("Backdrop Light and Dark row highlight tokens resolve distinctly")
    @MainActor
    func backdropHighlightColors() {
        let light = ContextBackdropView.rowHighlightColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let dark = ContextBackdropView.rowHighlightColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var dr: CGFloat = 0, dg: CGFloat = 0, db: CGFloat = 0, da: CGFloat = 0
        light.getRed(&lr, green: &lg, blue: &lb, alpha: &la)
        dark.getRed(&dr, green: &dg, blue: &db, alpha: &da)
        #expect(abs(la - 0.2) < 0.01)
        #expect(abs(da - 0.15) < 0.01)
        #expect(dr > 0.99)
    }
}
