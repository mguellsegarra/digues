import Chatmail
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

struct PeerInfoPhoto: Sendable {
    let path: String
    let width: CGFloat
    let image: UIImage
    let shadedImage: UIImage

    static func path(chat: ChatInfo?, peer: PeerContact?) -> String? {
        guard let chat, !chat.isSelfTalk, !chat.isDeviceChat else { return nil }
        return chat.profileImage ?? (chat.chatType == "Single" ? peer?.profileImage : nil)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    @concurrent static func load(path: String?, width: CGFloat) async -> Self? {
        guard !Task.isCancelled, let path,
            let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 1_300), let cg = image.cgImage
        else { return nil }
        guard !Task.isCancelled else { return nil }
        return Self(path: path, width: width, image: image, shadedImage: lowerBlur(cg, width: width) ?? image)
    }

    /// Blur the same texture coordinates as the sharp image so the portrait stays registered while its mask changes shape.
    private static func lowerBlur(_ cgImage: CGImage, width: CGFloat) -> UIImage? {
        guard width > 0 else { return nil }
        let input = CIImage(cgImage: cgImage)
        let height = width + 98
        let pixelsPerPoint = min(input.extent.width / width, input.extent.height / height)
        let bottom = input.extent.midY - height * pixelsPerPoint / 2
        let mask = CIFilter.linearGradient()
        mask.point0 = CGPoint(x: 0, y: bottom)
        mask.color0 = .white
        mask.point1 = CGPoint(x: 0, y: bottom + PeerInfoHeaderLayout.bottomShade * pixelsPerPoint)
        mask.color1 = .black
        let blur = CIFilter.maskedVariableBlur()
        blur.inputImage = input.clampedToExtent()
        blur.mask = mask.outputImage
        blur.radius = Float(15 * pixelsPerPoint)
        guard let result = blur.outputImage, let rendered = context.createCGImage(result, from: input.extent) else { return nil }
        return UIImage(cgImage: rendered)
    }
}
