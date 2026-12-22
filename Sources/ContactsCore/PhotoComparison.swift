import CoreGraphics
import Foundation
import ImageIO

/// Services often save a photo again in another format or size. That is not a new photo.
enum PhotoComparison {
    static func looksSame(_ a: Data, _ b: Data) -> Bool {
        guard let (x, shapeX) = sample(a), let (y, shapeY) = sample(b), abs(shapeX - shapeY) < 0.02 else { return false }
        var total = 0, largest = 0
        for i in x.indices where i % 4 != 3 {
            let d = abs(Int(x[i]) - Int(y[i]))
            total += d
            largest = max(largest, d)
        }
        return Double(total) / Double(side * side * 3) < 3 && largest < 40
    }

    private static let side = 32

    /// A tiny copy, and width divided by height.
    private static func sample(_ data: Data) -> ([UInt8], Double)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let bytes = context.data else { return nil }
        return (Array(UnsafeRawBufferPointer(start: bytes, count: side * side * 4)), Double(image.width) / Double(max(1, image.height)))
    }
}
