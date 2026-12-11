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
        #expect(QRImage.decode(png) == text)
    }

    @Test(arguments: [
        "https://i.digues.me/#0123456789ABCDEF0123456789ABCDEF01234567&a=alice%40nine.testrun.org&n=Alice&i=abcdefghijklmnop&s=qrstuvwxyz123456",
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=alice%40nine.testrun.org&n=Alice&i=abcdefghijklmnop&s=qrstuvwxyz123456",
    ])
    func highErrorCorrectionQRWithCenterBadgeStillDecodes(invite: String) throws {
        let cg = try #require(QRImage.renderCGImage(invite, highErrorCorrection: true))
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240))
        let image = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
            ctx.cgContext.interpolationQuality = .none
            UIImage(cgImage: cg).draw(in: CGRect(x: 20, y: 20, width: 200, height: 200))
            // Matches QRCodeImage's centered 44x44 badge overlay.
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 98, y: 98, width: 44, height: 44), cornerRadius: 12).fill()
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(x: 102, y: 102, width: 36, height: 36), cornerRadius: 8).fill()
        }
        let png = try #require(image.pngData())
        #expect(QRImage.decode(png) == invite)
    }
}
