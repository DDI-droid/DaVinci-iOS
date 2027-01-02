import UIKit

/// Samples the same semibold title that the opening renders, on the design's three-point grid.
enum OpeningRaster {
    static let width = 1366
    static let height = 1024
    static let words = "DaVinci Engine"
    static let font = UIFont.systemFont(ofSize: 124, weight: .semibold)
    static let attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: -3.1, .foregroundColor: UIColor.white]

    static func goals() -> [[SIMD2<Float>]] {
        let measured = (words as NSString).size(withAttributes: attributes).width
        let left = (CGFloat(width) - measured) / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: 240), format: format)
        var prefix = ""
        var result: [[SIMD2<Float>]] = []
        for char in words {
            defer { prefix.append(char) }
            if char == " " { continue }
            let at = left + (prefix as NSString).size(withAttributes: attributes).width
            let image = renderer.image { _ in
                (String(char) as NSString).draw(at: CGPoint(x: at, y: (240 - font.lineHeight) / 2), withAttributes: attributes)
            }
            guard let cg = image.cgImage else { continue }
            var pixels = [UInt8](repeating: 0, count: width * 240 * 4)
            guard let context = CGContext(data: &pixels, width: width, height: 240, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.translateBy(x: 0, y: 240)
            context.scaleBy(x: 1, y: -1)
            context.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: 240))
            let x0 = Int(floor(at)) - 6
            var points: [SIMD2<Float>] = []
            for y in stride(from: 0, to: 240, by: 3) {
                for x in stride(from: 0, to: 130, by: 3) {
                    let pixelX = x0 + x
                    guard pixelX >= 0 && pixelX < width else { continue }
                    let alpha = pixels[(y * width + pixelX) * 4 + 3]
                    if alpha > 127 { points.append(SIMD2(Float(pixelX - width / 2), Float(y - 120))) }
                }
            }
            result.append(points)
        }
        return result
    }

    static func title() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(height)), format: format).image { _ in
            let size = (words as NSString).size(withAttributes: attributes)
            (words as NSString).draw(at: CGPoint(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2), withAttributes: attributes)
        }
    }
}
