import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum UserImageProcessingError: Error {
    case invalidImage
    case encodingFailed
    case imageTooLarge
}

/// UIImage is immutable here; the background task only reads it to encode JPEG data.
private final class ImageTransferBox: @unchecked Sendable {
    let image: UIImage

    init(_ image: UIImage) {
        self.image = image
    }
}

private final class CGImageTransferBox: @unchecked Sendable {
    let image: CGImage

    nonisolated init(_ image: CGImage) {
        self.image = image
    }
}

enum UserImageProcessor {
    static let maximumUploadBytes = 5 * 1024 * 1024
    private static let maximumSourceBytes = 40 * 1024 * 1024

    /// Decodes only the pixels needed for display. ImageIO performs thumbnail
    /// creation off the main actor, avoiding a full-resolution UIImage decode.
    @MainActor
    static func downsampledImage(
        from sourceData: Data,
        maxPixelDimension: Int
    ) async throws -> UIImage {
        guard !sourceData.isEmpty, sourceData.count <= maximumSourceBytes else {
            throw UserImageProcessingError.imageTooLarge
        }

        let pixelLimit = max(64, maxPixelDimension)
        let imageBox = try await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil) else {
                throw UserImageProcessingError.invalidImage
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            ) else {
                throw UserImageProcessingError.invalidImage
            }
            return CGImageTransferBox(thumbnail)
        }.value
        return UIImage(cgImage: imageBox.image)
    }

    /// Encodes an immutable picker image off the main actor, then downsamples it.
    static func prepareJPEGData(
        from image: UIImage,
        maxPixelDimension: Int,
        compressionQuality: Double = 0.8
    ) async throws -> Data {
        let imageBox = ImageTransferBox(image)
        let sourceData = try await Task.detached(priority: .userInitiated) {
            guard let data = imageBox.image.jpegData(compressionQuality: 0.92) else {
                throw UserImageProcessingError.encodingFailed
            }
            return data
        }.value

        return try await prepareJPEGData(
            from: sourceData,
            maxPixelDimension: maxPixelDimension,
            compressionQuality: compressionQuality
        )
    }

    /// Downsamples and JPEG-encodes image data away from the main actor.
    static func prepareJPEGData(
        from sourceData: Data,
        maxPixelDimension: Int,
        compressionQuality: Double = 0.8
    ) async throws -> Data {
        guard !sourceData.isEmpty, sourceData.count <= maximumSourceBytes else {
            throw UserImageProcessingError.imageTooLarge
        }

        let pixelLimit = max(64, maxPixelDimension)
        let quality = min(max(compressionQuality, 0.1), 1.0)

        let preparedData = try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil) else {
                throw UserImageProcessingError.invalidImage
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            ) else {
                throw UserImageProcessingError.invalidImage
            }

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                throw UserImageProcessingError.encodingFailed
            }

            CGImageDestinationAddImage(
                destination,
                thumbnail,
                [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            )
            guard CGImageDestinationFinalize(destination) else {
                throw UserImageProcessingError.encodingFailed
            }
            return output as Data
        }.value

        guard !preparedData.isEmpty, preparedData.count <= maximumUploadBytes else {
            throw UserImageProcessingError.imageTooLarge
        }
        return preparedData
    }
}
