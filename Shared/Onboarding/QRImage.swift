import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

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

    static func renderCGImage(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}
