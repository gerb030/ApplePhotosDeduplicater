import Foundation

/// A photo from the library, reduced to the values the app needs. Sendable, so it can cross actors.
struct PhotoItem: Identifiable, Hashable, Sendable {
    /// `PHAsset.localIdentifier`.
    let id: String
    let creationDate: Date
    let burstIdentifier: String?
    let isFavorite: Bool
    let pixelWidth: Int
    let pixelHeight: Int

    var aspectRatio: Double {
        guard pixelHeight > 0 else { return 4.0 / 3.0 }
        return Double(pixelWidth) / Double(pixelHeight)
    }
}

/// What the on-device analysis produced for one photo.
struct PhotoMeasurement: Sendable {
    /// Distance-comparable Vision feature print.
    let featurePrint: FeaturePrint
    /// Variance-of-Laplacian sharpness of the sharpest regions. Higher is sharper; only comparable within a group.
    let sharpness: Double
    /// JPEG (long edge ~`ImageAnalyzer.workingSize`) used for thumbnails and sent to the models.
    let jpeg: Data
}
