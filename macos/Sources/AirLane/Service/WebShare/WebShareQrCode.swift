import AppKit
import CoreImage
import Foundation

/// Renders web share link QR codes with the system CoreImage generator —
/// zero external dependencies. Squares are drawn crisp (nearest-neighbor
/// upscale of the module bitmap); the rounded module styling of the Windows
/// canvas is intentionally not reproduced.
enum WebShareQrCodeRenderer {
    /// Error correction level M, matching the reference QR parameters.
    static let inputCorrectionLevel = "M"
    /// Square render side in points; chosen so phone cameras resolve the
    /// modules at arm's length.
    static let defaultSideLength = 256

    /// Renders `text` as a square QR image, or nil when CoreImage cannot
    /// produce a code for it.
    static func render(text: String, sideLength: Int = defaultSideLength) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        let message = Data(text.utf8)
        guard !message.isEmpty else { return nil }
        filter.setValue(message, forKey: "inputMessage")
        filter.setValue(inputCorrectionLevel, forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage, !code.extent.isEmpty else { return nil }

        let context = CIContext()
        guard let moduleImage = context.createCGImage(code, from: code.extent) else { return nil }

        let side = max(1, sideLength)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: side, height: side)

        // Nearest-neighbor upscale keeps the module edges hard; linear
        // filtering would blur them at the render size.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let bitmapContext = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = bitmapContext
        bitmapContext.imageInterpolation = .none
        NSImage(
            cgImage: moduleImage,
            size: NSSize(width: moduleImage.width, height: moduleImage.height)
        )
        .draw(in: NSRect(x: 0, y: 0, width: side, height: side))

        let image = NSImage(size: NSSize(width: side, height: side))
        image.addRepresentation(rep)
        return image
    }
}
