import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Vision feature print, wrapped so the rest of the app doesn't depend on Vision types.
struct FeaturePrint: Sendable {
    let observation: FeaturePrintObservation

    /// 0 = identical. Near-duplicates are usually below 0.3, unrelated photos above 1.0.
    func distance(to other: FeaturePrint) -> Double? {
        try? observation.distance(to: other.observation)
    }
}

/// On-device analysis: feature prints (for similarity) and a sharpness score (for picking the sharpest shot).
enum ImageAnalyzer {
    /// Long edge, in pixels, of the image fetched for analysis, thumbnails and the models.
    static let workingSize: CGFloat = 1024

    static func measure(_ image: CGImage) async throws -> PhotoMeasurement {
        let observation = try await GenerateImageFeaturePrintRequest().perform(on: image)
        guard let jpeg = jpegData(image, maxSide: Int(workingSize), quality: 0.82) else {
            throw AnalyzerError.encodingFailed
        }
        return PhotoMeasurement(
            featurePrint: FeaturePrint(observation: observation),
            sharpness: sharpness(image),
            jpeg: jpeg
        )
    }

    enum AnalyzerError: LocalizedError {
        case encodingFailed
        var errorDescription: String? { "Could not encode the photo as JPEG." }
    }

    // MARK: Sharpness

    /// Variance of the Laplacian, computed per tile on a grayscale copy (long edge `side` px). Returns the mean of the
    /// sharpest quarter of tiles, so a sharp subject against a soft background still scores as sharp, while motion
    /// blur and camera shake (which soften everything) score low.
    static func sharpness(_ image: CGImage, side: Int = 768) -> Double {
        let scale = Double(side) / Double(max(image.width, image.height))
        let width = max(8, Int(Double(image.width) * min(1, scale)))
        let height = max(8, Int(Double(image.height) * min(1, scale)))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return 0 }

        let tiles = 4
        var sums = [Double](repeating: 0, count: tiles * tiles)
        var squares = [Double](repeating: 0, count: tiles * tiles)
        var counts = [Double](repeating: 0, count: tiles * tiles)
        for y in 1..<(height - 1) {
            let row = y * width
            let tileY = min(tiles - 1, y * tiles / height)
            for x in 1..<(width - 1) {
                let i = row + x
                let laplacian = Double(pixels[i - 1]) + Double(pixels[i + 1]) + Double(pixels[i - width])
                    + Double(pixels[i + width]) - 4 * Double(pixels[i])
                let tile = tileY * tiles + min(tiles - 1, x * tiles / width)
                sums[tile] += laplacian
                squares[tile] += laplacian * laplacian
                counts[tile] += 1
            }
        }
        let variances = (0..<(tiles * tiles)).map { t -> Double in
            guard counts[t] > 0 else { return 0 }
            let mean = sums[t] / counts[t]
            return squares[t] / counts[t] - mean * mean
        }.sorted(by: >)
        let top = variances.prefix(tiles * tiles / 4)
        return top.reduce(0, +) / Double(top.count)
    }

    // MARK: Image helpers

    static func jpegData(_ image: CGImage, maxSide: Int, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let scaled = downscale(image, maxSide: maxSide) ?? image
        CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func downscale(_ image: CGImage, maxSide: Int) -> CGImage? {
        let longEdge = max(image.width, image.height)
        guard longEdge > maxSide else { return image }
        let scale = Double(maxSide) / Double(longEdge)
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
