import CoreImage
import Testing
import UIKit

@testable import Digues

@MainActor
struct SecondDeviceQRTests {
    @Test func decodesQRFromImageData() throws {
        let text = "DCBACKUP3:test-ticket"
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8)]))
        let qr = try #require(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let cg = try #require(CIContext().createCGImage(qr, from: qr.extent))
        let png = try #require(UIImage(cgImage: cg).pngData())
        #expect(SecondDeviceView.decodeQR(png) == text)
    }
}
