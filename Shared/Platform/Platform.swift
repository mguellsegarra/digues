#if canImport(UIKit)
    import UIKit

    typealias PlatformColor = UIColor
    typealias PlatformImage = UIImage
    typealias PlatformFont = UIFont
#else
    import AppKit

    typealias PlatformColor = NSColor
    typealias PlatformImage = NSImage
    typealias PlatformFont = NSFont
#endif
