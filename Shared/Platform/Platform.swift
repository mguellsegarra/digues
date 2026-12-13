#if canImport(UIKit)
    import UIKit

    typealias PlatformColor = UIColor
    typealias PlatformImage = UIImage
#else
    import AppKit

    typealias PlatformColor = NSColor
    typealias PlatformImage = NSImage
#endif
