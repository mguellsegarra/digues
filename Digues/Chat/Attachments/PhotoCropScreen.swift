import CoreImage
import PhotoCrop
import SwiftUI

/// Crops a picture to send, or a group photo inside a circle (`round`, starting from a centred square).
struct PhotoCropScreen: View {
    let image: UIImage
    let initial: MediaCropState
    var round = false
    let finish: (UIImage, MediaCropState) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var surface: MediaCropView?
    @State private var changed = false
    @State private var discard = false
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            let side = geometry.size.width > geometry.size.height
            let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                CropSurface(image: image, initial: initial, round: round, surface: $surface, changed: $changed)
                Button("Reset") { surface?.reset(animated: true) }
                    .font(DiguesFont(size: 13, weight: .semibold)).opacity(changed ? 1 : 0).disabled(!changed)
                    .frame(width: side ? 61 : nil, height: side ? nil : 24)
                toolbar(side: side)
                    .padding(side ? .vertical : .horizontal, 24)
                    .frame(width: side ? 60 : nil, height: side ? nil : 60)
            }
        }
        .background(Color(white: 0.05).ignoresSafeArea()).buttonStyle(.plain)
        .foregroundStyle(.white).preferredColorScheme(.dark).disabled(saving)
        .onAppear { changed = !round && !initial.isDefault }
        .alert(round ? Text("Couldn't read that image.") : Text("Couldn't send"), isPresented: $failed) {
            Button("OK") {}
        } message: {
            if !round { Text("The attachment could not be prepared. Try again.") }
        }
    }

    private func toolbar(side: Bool) -> some View {
        let stack = side ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            Button {
                guard let surface, !surface.isTracking, !surface.isAnimating else { return }
                if surface.state != initial || surface.hasPendingConfirmation { discard = true } else { dismiss() }
            } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .glassEffect().accessibilityLabel("Cancel")
            .diguesAlert(isPresented: $discard) {
                [
                    .cancel(),
                    DiguesAlertAction("Discard", style: .defaultDestructive) { dismiss() },
                ]
            }
            Spacer()
            stack {
                Button {
                    surface?.rotate90(animated: true)
                } label: {
                    icon("PhotoRotate")
                }.accessibilityLabel("Rotate")
                Button {
                    surface?.toggleMirror()
                } label: {
                    icon("PhotoFlip")
                }.accessibilityLabel("Flip")
                if !round { aspectMenu }
            }.glassEffect(.regular.interactive(), in: Capsule())
            Spacer()
            Button(action: commit) {
                Image(systemName: "checkmark").frame(width: 44, height: 44)
            }.glassEffect(.regular.tint(.blue)).accessibilityLabel("Done")
        }
    }

    private var aspectMenu: some View {
        Menu {
            if let surface {
                ForEach(Array(mediaCropAspectPresets.enumerated()), id: \.offset) { _, preset in
                    Button(
                        mediaCropPresetTitle(
                            preset, displayedSize: mediaCropDisplayedSize(surface.state),
                            strings: (String(localized: "Original"), String(localized: "Square")))
                    ) {
                        surface.setLockedAspectRatio(
                            mediaCropLockedRatio(for: preset, state: surface.state), animated: true)
                    }
                }
            }
        } label: {
            icon("PhotoAspectRatio")
        }.accessibilityLabel("Aspect Ratio")
    }

    private func icon(_ name: String) -> some View {
        Image(name).resizable().scaledToFit().frame(width: 25, height: 25).frame(width: 46, height: 44)
    }

    private func commit() {
        guard let surface, !saving, !surface.isTracking else { return }
        surface.confirmImmediately()
        guard !surface.isAnimating else { return }
        let state = surface.state
        guard round || state != initial else { dismiss(); return }
        saving = true
        Task {
            if let output = await Self.render(image, state: state) {
                finish(output, state)
                dismiss()
            } else {
                failed = true
            }
            saving = false
        }
    }

    @concurrent static func render(_ image: UIImage, state: MediaCropState) async -> UIImage? {
        guard let raw = CIImage(image: image) else { return nil }
        let source = raw.oriented(imageOrientation(image.imageOrientation))
        let size = mediaCropDisplayedSize(state)
        let frame = CGRect(
            origin: .zero, size: CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded())))
        let placement = mediaCropContentPlacement(cropRect: state.cropRect, state: state, frame: frame)
        let transform = MediaEditorPerspectiveHomography(perspective: state.perspective, size: state.originalSize)
        let angle = mediaCropContentAngle(state)
        func corner(_ x: CGFloat, _ y: CGFloat) -> CIVector {
            let p = transform.apply(
                CGPoint(x: x * state.originalSize.width * (state.mirrored ? -1 : 1), y: y * state.originalSize.height)
            )
            .applying(CGAffineTransform(rotationAngle: angle))
            return CIVector(
                x: placement.center.x + p.x * placement.scale, y: frame.height - placement.center.y - p.y * placement.scale)
        }
        let warped = source.applyingFilter(
            "CIPerspectiveTransform",
            parameters: [
                "inputTopLeft": corner(-0.5, -0.5), "inputTopRight": corner(0.5, -0.5),
                "inputBottomLeft": corner(-0.5, 0.5), "inputBottomRight": corner(0.5, 0.5),
            ])
        guard let cg = CIContext().createCGImage(warped, from: frame) else { return nil }
        return UIImage(cgImage: cg)
    }

    private nonisolated static func imageOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}

private struct CropSurface: UIViewRepresentable {
    let image: UIImage
    let initial: MediaCropState
    let round: Bool
    @Binding var surface: MediaCropView?
    @Binding var changed: Bool

    func makeUIView(context: Context) -> CropContainer {
        let view = MediaCropView(image: image, state: initial, hasRotationWheel: true, hasPerspective: true)
        view.isRound = round
        view.hapticsEnabled = DiguesHaptics.isEnabled
        view.stateUpdated = { [initial] in changed = round ? $0 != initial : !$0.isDefault }
        Task { @MainActor in surface = view }
        return CropContainer(view)
    }

    func updateUIView(_ uiView: CropContainer, context: Context) {}
}

private final class CropContainer: UIView {
    let crop: MediaCropView
    init(_ crop: MediaCropView) {
        self.crop = crop
        super.init(frame: .zero)
        addSubview(crop)
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 40, bounds.height > 180, bounds != crop.frame else { return }
        crop.frame = bounds
        if bounds.width > bounds.height {
            let container = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 162))
            crop.update(
                containerFrame: container,
                rotationDialFrame: CGRect(x: container.maxX + 62, y: 0, width: 100, height: bounds.height),
                rotationDialAxis: .vertical(clockwise: true),
                selectorFrame: CGRect(x: container.maxX, y: 0, width: 50, height: bounds.height), transition: .immediate)
            return
        }
        let container = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 153)
        let top = mediaCropAvailableArea(container: container).maxY + 16
        crop.update(
            containerFrame: container, rotationDialFrame: CGRect(x: 0, y: top + 62, width: bounds.width, height: 28),
            selectorFrame: CGRect(x: 0, y: top, width: bounds.width, height: 50), transition: .immediate)
    }
}
