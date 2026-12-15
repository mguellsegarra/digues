import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// App mark centered over an invite QR code; switches between Digues and Delta Chat codes.
nonisolated enum QRBadge: CaseIterable, Equatable, Hashable, Sendable {
    case digues
    case deltaChat

    var title: String {
        switch self {
        case .digues: "Digues"
        case .deltaChat: "Delta Chat"
        }
    }

    var assetName: String {
        switch self {
        case .digues: "QRBadgeDigues"
        case .deltaChat: "QRBadgeDeltaChat"
        }
    }

    var clipsToIconShape: Bool { self == .digues }
}

extension DeepLink {
    /// Uses Digues's invite host for `.digues` and keeps core's host for `.deltaChat`.
    static func shareable(_ invite: String, for badge: QRBadge) -> String {
        badge == .deltaChat ? invite : shareable(invite)
    }
}

/// Encodes and decodes QR codes (invites, second-device transfers, scanned screenshots).
nonisolated enum QRImage {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func decode(_ data: Data) -> String? {
        guard let image = CIImage(data: data),
            let detector = CIDetector(
                ofType: CIDetectorTypeQRCode, context: nil,
                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { return nil }
        return detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }

    static func renderCGImage(_ text: String, highErrorCorrection: Bool = false) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = highErrorCorrection ? "H" : "M"
        guard let output = filter.outputImage else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}
