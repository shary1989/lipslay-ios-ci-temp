import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreTransferable
import UniformTypeIdentifiers

/// High-DPI native QR Code engine powered by `CoreImage.CIFilter.qrCodeGenerator()`.
enum QRCodeGenerator {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Generates a crisp, nearest-neighbor scaled QR `UIImage` suitable for print and retina screens.
    static func generate(from string: String, targetDimension: CGFloat = 960) -> UIImage {
        let payload = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else {
            return UIImage(systemName: "qrcode") ?? UIImage()
        }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "H"

        guard let outputImage = filter.outputImage else {
            return UIImage(systemName: "qrcode") ?? UIImage()
        }

        let extent = outputImage.extent.integral
        let scale = max(12.0, floor(targetDimension / max(extent.width, extent.height)))
        let scaledImage = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        // Composite onto a pure opaque white background so dark-mode share previews never invert modules
        let whiteBackground = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 1)).cropped(to: scaledImage.extent)
        let composited = scaledImage.composited(over: whiteBackground)

        guard let cgImage = ciContext.createCGImage(composited, from: composited.extent) else {
            return UIImage(systemName: "qrcode") ?? UIImage()
        }

        return UIImage(cgImage: cgImage, scale: 3.0, orientation: .up)
    }

    /// Renders a clean shareable Partner Poster Card containing the high-DPI QR, title, promo code, and shortlink.
    static func renderBrandedCard(
        urlString: String,
        title: String,
        promoCode: String? = nil
    ) -> UIImage {
        let qrImage = generate(from: urlString, targetDimension: 720)
        let cardSize = CGSize(width: 900, height: 1120)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: cardSize, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext

            // Navy canvas
            UIColor(red: 15.0 / 255.0, green: 42.0 / 255.0, blue: 67.0 / 255.0, alpha: 1.0).setFill()
            cg.fill(CGRect(origin: .zero, size: cardSize))

            // White QR card container
            let innerRect = CGRect(x: 70, y: 150, width: 760, height: 760)
            let rounded = UIBezierPath(roundedRect: innerRect, cornerRadius: 44)
            UIColor.white.setFill()
            rounded.fill()

            // Header brand text
            let brandAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .bold),
                .foregroundColor: UIColor(red: 212.0 / 255.0, green: 175.0 / 255.0, blue: 55.0 / 255.0, alpha: 1.0)
            ]
            let brandTitle = "LIPSLAY PARTNER HUB" as NSString
            let brandSize = brandTitle.size(withAttributes: brandAttrs)
            brandTitle.draw(
                at: CGPoint(x: (cardSize.width - brandSize.width) / 2.0, y: 66),
                withAttributes: brandAttrs
            )

            // Crisp QR code centered inside white container
            let qrRect = CGRect(x: 130, y: 210, width: 640, height: 640)
            qrImage.interpolationQuality(in: cg, rect: qrRect)

            // Footer title & URL
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingTail

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 32, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            (title as NSString).draw(
                in: CGRect(x: 60, y: 940, width: 780, height: 46),
                withAttributes: titleAttrs
            )

            let subtitleText: String
            if let promoCode, !promoCode.isEmpty {
                subtitleText = "Code: \(promoCode.uppercased())  •  \(urlString)"
            } else {
                subtitleText = urlString
            }

            let urlAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 22, weight: .medium),
                .foregroundColor: UIColor(white: 0.86, alpha: 1.0),
                .paragraphStyle: paragraph
            ]
            (subtitleText as NSString).draw(
                in: CGRect(x: 50, y: 998, width: 800, height: 64),
                withAttributes: urlAttrs
            )
        }
    }
}

private extension UIImage {
    func interpolationQuality(in context: CGContext, rect: CGRect) {
        context.saveGState()
        context.interpolationQuality = .none
        self.draw(in: rect)
        context.restoreGState()
    }
}

/// `Transferable` & `Sendable` PNG wrapper so SwiftUI `ShareLink` natively exports crisp QR codes to AirDrop, WhatsApp, Files, etc.
struct ShareableQRImage: Transferable, Sendable {
    let pngData: Data
    let filename: String

    init(uiImage: UIImage, filename: String) {
        self.pngData = uiImage.pngData() ?? Data()
        self.filename = filename
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.pngData
        }
        .suggestedFileName { item in
            item.filename.hasSuffix(".png") ? item.filename : "\(item.filename).png"
        }
    }
}

/// Saves a rendered `UIImage` into the user's iOS Photo Library with completion callback.
final class PhotoLibraryImageSaver: NSObject {
    private var onComplete: ((Error?) -> Void)?

    func save(_ image: UIImage, completion: @escaping (Error?) -> Void) {
        self.onComplete = completion
        UIImageWriteToSavedPhotosAlbum(
            image,
            self,
            #selector(didFinishSaving(_:didFinishSavingWithError:contextInfo:)),
            nil
        )
    }

    @objc private func didFinishSaving(
        _ image: UIImage,
        didFinishSavingWithError error: Error?,
        contextInfo: UnsafeRawPointer?
    ) {
        onComplete?(error)
        onComplete = nil
    }
}
