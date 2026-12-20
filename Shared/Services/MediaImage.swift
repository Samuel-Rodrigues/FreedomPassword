import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Photo decoding with ImageIO, from memory to memory (nothing decrypted touches the disk). Call off the main thread.
nonisolated enum MediaImage {
    /// The small version of a photo or the cover of a video, shown in grids.
    struct Preview: Sendable {
        let jpeg: Data
        let capturedAt: Date?
        /// Videos only, in seconds.
        var duration: Double?
    }

    /// Longest side of a preview, in pixels.
    static let previewSide = 480
    /// Longest side shown full screen: enough to zoom in without keeping a 48 MP bitmap.
    static let viewerSide = 4096

    /// nil when the data is not an image this system can read.
    static func preview(of data: Data) -> Preview? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = decode(source, maximumSide: previewSide), let jpeg = jpeg(image) else { return nil }
        return Preview(jpeg: jpeg, capturedAt: captureDate(source))
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    static func decode(_ data: Data, maximumSide: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { decode($0, maximumSide: maximumSide) }
    }

    /// Scaled down (never up) and turned upright as the photo's orientation says.
    private static func decode(_ source: CGImageSource, maximumSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSide,
        ] as CFDictionary)
    }

    private static func captureDate(_ source: CGImageSource) -> Date? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        guard let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }
}
