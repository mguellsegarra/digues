import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Debug snapshots keep the app behind other windows and off every display.
@MainActor
enum Snapshot {
    static let isEnabled: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-DiguesSnapshot")
        #else
            false
        #endif
    }()

    static let isInteractive = isEnabled && ProcessInfo.processInfo.arguments.contains("-DiguesSnapshotInteractive")
    static let usesNetwork = isEnabled && ProcessInfo.processInfo.arguments.contains("-DiguesSnapshotNetwork")

    #if DEBUG
        private static var trigger: (any DispatchSourceSignal)?
        private static let writer = DispatchQueue(label: "Digues.Snapshot", qos: .userInitiated)
        private static var quitTask: Task<Void, Never>?

        private static var outputURL: URL? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-DiguesSnapshotPNG"), index + 1 < arguments.count else { return nil }
            return URL(fileURLWithPath: arguments[index + 1])
        }

        /// `-DiguesSnapshotSize 1200x800` sets the content size, also beyond the screen's height.
        private static var contentSize: NSSize? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-DiguesSnapshotSize"), index + 1 < arguments.count else { return nil }
            let parts = arguments[index + 1].split(separator: "x").compactMap { Double($0) }
            return parts.count == 2 ? NSSize(width: parts[0], height: parts[1]) : nil
        }

        private static var offscreenX: CGFloat { (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 2000 }
    #endif

    static func run(_ controller: MainWindowController) {
        #if DEBUG
            let url = outputURL
            if let url {
                signal(SIGUSR1, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: writer)
                source.setEventHandler(handler: { @Sendable [weak controller] in
                    guard let controller else { return }
                    capture(controller, to: url)
                })
                trigger = source
                source.resume()
            }
            // Menus and sheets use nested event loops where application update notifications may stop.
            let loop = CFRunLoopGetMain()
            let move = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
                MainActor.assumeIsolated {
                    let screens = NSScreen.screens.map(\.frame)
                    for window in NSApp.windows where window.isVisible && window.sheetParent == nil {
                        guard screens.contains(where: { $0.intersects(window.frame) }) else { continue }
                        window.setFrameOrigin(NSPoint(x: offscreenX + window.frame.minX, y: window.frame.minY))
                    }
                }
            }
            CFRunLoopAddObserver(loop, move, .commonModes)
            controller.onContentReady = { [weak controller] in
                guard let window = controller?.window else { return }
                if let size = contentSize { window.setContentSize(size) }
                window.setFrameOrigin(NSPoint(x: offscreenX, y: 0))
                window.orderBack(nil)
                print("window \(window.windowNumber)")
                fflush(stdout)
                if let url, let controller { writer.async { capture(controller, to: url) } }
                guard !isInteractive else { return }
                quitTask?.cancel()
                quitTask = Task {
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                    if !Task.isCancelled { writer.async { exit(0) } }
                }
            }
        #endif
    }

    #if DEBUG
        private nonisolated static func capture(_ controller: MainWindowController, to url: URL) {
            do {
                let requested = try requestedWindow(at: url)
                RunLoop.main.perform(inModes: [.default, .eventTracking, .modalPanel]) {
                    MainActor.assumeIsolated {
                        do {
                            let window: NSWindow? =
                                switch requested {
                                case .main: controller.window
                                case .number(let number): NSApp.window(withWindowNumber: number)
                                case .menu: NSApp.windows.last { $0.isVisible && $0.level == .popUpMenu && $0.parent == nil }
                                }
                            guard let window else { throw CaptureError.missingWindow }
                            let image = try render(window)
                            let number = window.windowNumber
                            writer.async {
                                do {
                                    try write(image, to: url)
                                    print("snapshot \(number) \(image.width)x\(image.height)")
                                    fflush(stdout)
                                } catch { report(error) }
                            }
                        } catch { report(error) }
                    }
                }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            } catch { report(error) }
        }

        private nonisolated static func report(_ error: any Error) {
            print("snapshot-error \(error.localizedDescription)")
            fflush(stdout)
        }

        private enum Target { case main, menu, number(Int) }

        private nonisolated static func requestedWindow(at url: URL) throws -> Target {
            do {
                let text = try String(contentsOf: url.appendingPathExtension("window"), encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if text == "menu" { return .menu }
                guard let number = Int(text) else { throw CaptureError.missingWindow }
                return .number(number)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return .main
            }
        }

        static func render(_ candidate: NSWindow, opaque: Bool = true) throws -> CGImage {
            // WindowServer lists the glass decoration of a menu; its parent owns the menu item views.
            let hasMenuBackdrop = candidate.level == .popUpMenu && candidate.contentView is NSGlassEffectView
            let window = (hasMenuBackdrop ? candidate.parent : nil) ?? candidate
            guard let frame = window.contentView?.superview else { throw CaptureError.render }
            frame.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            // Child windows (floating panels) keep their transparent corners.
            let windows = (window.attachedSheet.map { [($0, true)] } ?? []) + (window.childWindows ?? []).map { ($0, false) }
            // An open menu is a child too, and rendering it would lead back to this window.
            let overlays = try windows.filter { $0.0.isVisible && $0.0.level != .popUpMenu }
                .map { overlay, opaque in
                    (try render(overlay, opaque: opaque), overlay.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY))
                }
            var result: CGImage?
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                let bounds = frame.bounds
                guard !bounds.isEmpty, let bitmap = frame.bitmapImageRepForCachingDisplay(in: bounds) else { return }
                frame.cacheDisplay(in: bounds, to: bitmap)
                guard let image = bitmap.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
                    let canvas = CGContext(
                        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space,
                        bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
                else { return }
                let pixels = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                let background = window.backgroundColor ?? .windowBackgroundColor
                if opaque {
                    canvas.setFillColor((background.alphaComponent < 1 ? NSColor.windowBackgroundColor : background).cgColor)
                    canvas.fill(pixels)
                }
                canvas.draw(image, in: pixels)
                canvas.scaleBy(x: pixels.width / bounds.width, y: pixels.height / bounds.height)
                for (image, rect) in overlays { canvas.draw(image, in: rect) }
                result = canvas.makeImage()
            }
            guard let result else { throw CaptureError.render }
            return result
        }

        nonisolated static func write(_ image: CGImage, to url: URL) throws {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw CaptureError.render
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CaptureError.render }
            try (data as Data).write(to: url, options: .atomic)
        }

        private enum CaptureError: LocalizedError {
            case missingWindow, render
            var errorDescription: String? {
                switch self {
                case .missingWindow: String(localized: "The requested window is unavailable.")
                case .render: String(localized: "The window snapshot could not be rendered.")
                }
            }
        }
    #endif
}

@MainActor
class DiguesWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        Snapshot.isEnabled ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}
