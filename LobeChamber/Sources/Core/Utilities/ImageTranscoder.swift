import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageTranscoder {
    static func prepareForUpload(
        data: Data,
        filename: String,
        mimeType: String,
        maxDimension: CGFloat = 2048,
        quality: CGFloat = 0.85
    ) -> (data: Data, filename: String, mimeType: String, thumbnail: Data?) {
        let lowerMime = mimeType.lowercased()
        let lowerExt = (filename as NSString).pathExtension.lowercased()
        let isHEIC = lowerMime.contains("heic")
            || lowerMime.contains("heif")
            || lowerExt == "heic"
            || lowerExt == "heif"
        let isImage = isHEIC
            || lowerMime.hasPrefix("image/")
            || ["jpg", "jpeg", "png", "webp", "gif", "bmp", "tiff", "tif"].contains(lowerExt)

        guard isImage, !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return (data, filename, mimeType, nil)
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = CGFloat((properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0)
        let pixelHeight = CGFloat((properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0)
        let maxSide = max(pixelWidth, pixelHeight)
        let frameCount = CGImageSourceGetCount(source)
        let isAnimatedGIF = frameCount > 1 && (lowerMime == "image/gif" || lowerExt == "gif")

        let thumbnail = renderThumbnailJPEG(from: source, maxPixelSize: 240, quality: 0.72)

        if isAnimatedGIF {
            return (data, filename, mimeType.isEmpty ? "image/gif" : mimeType, thumbnail)
        }

        let needsResize = maxDimension > 0 && maxSide > maxDimension
        if !isHEIC && !needsResize {
            let resolvedMime = mimeType.isEmpty ? inferMimeType(forExtension: lowerExt) : mimeType
            return (data, filename, resolvedMime, thumbnail)
        }

        let targetSize = needsResize ? maxDimension : max(maxSide, 1)
        let hasAlpha = (properties?[kCGImagePropertyHasAlpha] as? Bool) ?? false
        let keepPNG = !isHEIC && hasAlpha && (lowerMime == "image/png" || lowerExt == "png")

        if keepPNG,
           let pngData = renderImage(from: source, maxPixelSize: targetSize, utType: UTType.png, quality: 1.0) {
            let outName = replaceExtension(filename, with: "png")
            return (pngData, outName, "image/png", thumbnail)
        }

        if let jpegData = renderImage(from: source, maxPixelSize: targetSize, utType: UTType.jpeg, quality: quality) {
            let outName = replaceExtension(filename, with: "jpg")
            return (jpegData, outName, "image/jpeg", thumbnail)
        }

        return (data, filename, mimeType.isEmpty ? inferMimeType(forExtension: lowerExt) : mimeType, thumbnail)
    }

    static func isHEICOrHEIF(filename: String, mimeType: String) -> Bool {
        let lowerMime = mimeType.lowercased()
        let lowerExt = (filename as NSString).pathExtension.lowercased()
        return lowerMime.contains("heic")
            || lowerMime.contains("heif")
            || lowerExt == "heic"
            || lowerExt == "heif"
    }

    private static func renderThumbnailJPEG(
        from source: CGImageSource,
        maxPixelSize: CGFloat,
        quality: CGFloat
    ) -> Data? {
        renderImage(from: source, maxPixelSize: maxPixelSize, utType: UTType.jpeg, quality: quality)
    }

    private static func renderImage(
        from source: CGImageSource,
        maxPixelSize: CGFloat,
        utType: UTType,
        quality: CGFloat
    ) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelSize.rounded())),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let clampedQuality = min(1.0, max(0.1, quality))
        let destProps: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: clampedQuality,
        ]
        CGImageDestinationAddImage(destination, cgImage, destProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }

    private static func replaceExtension(_ filename: String, with newExt: String) -> String {
        let ns = filename as NSString
        let base = ns.deletingPathExtension
        let safeBase = base.isEmpty ? "image" : base
        return "\(safeBase).\(newExt)"
    }

    private static func inferMimeType(forExtension ext: String) -> String {
        if let utType = UTType(filenameExtension: ext), let mime = utType.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }
}
