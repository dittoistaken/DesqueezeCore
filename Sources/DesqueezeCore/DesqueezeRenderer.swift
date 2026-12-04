import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum DesqueezeError: LocalizedError, Equatable {
    case unreadableSource(String)
    case renderFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableSource(let name): "Could not decode \(name)."
        case .renderFailed(let reason): "Render failed: \(reason)"
        }
    }
}

/// A small upright (display-oriented) render of the *squeezed* source.
/// The UI desqueezes it on screen with `DesqueezeGeometry.displayScale`, so a ratio
/// change never decodes the RAW again.
public struct DesqueezePreview: @unchecked Sendable {
    public let image: CGImage
    public let orientation: CGImagePropertyOrientation
    /// Full-resolution sensor size of the source, for exact output-size readouts.
    public let sensorSize: CGSize
}

public struct RenderResult: Sendable, Hashable {
    public let url: URL
    public let pixelSize: CGSize
}

/// Decodes, desqueezes and encodes. One frame at a time: a 61 MP ARW decode alone peaks
/// at about 1.5 GB (measured on a7R V files), so frames are never decoded in parallel.
public actor DesqueezeRenderer {
    public static let shared = DesqueezeRenderer()

    public static let softwareTag = "UnSqueeze"

    let context: CIContext

    public init() {
        context = CIContext(options: [
            .cacheIntermediates: false,
            .name: "UnSqueeze",
        ])
    }

    // MARK: Public API

    /// Small preview for the monitor. A draft RAW decode, *not* the embedded camera JPEG:
    /// Sony's embedded preview of portrait frames is cropped to 16:9, so frame guides
    /// drawn on it would be wrong.
    public func preview(of source: SourceImage, maxPixel: CGFloat = 1600) throws -> DesqueezePreview {
        try autoreleasepool {
            let decoded = try decode(source, maxPixel: maxPixel)
            let upright = Self.atOrigin(decoded.image.oriented(decoded.orientation))
            guard let cg = context.createCGImage(
                upright, from: upright.extent, format: .RGBA8, colorSpace: decoded.colorSpace
            ) else {
                throw DesqueezeError.renderFailed("preview")
            }
            return DesqueezePreview(image: cg, orientation: decoded.orientation, sensorSize: decoded.sensorSize)
        }
    }

    /// Full-resolution desqueeze into `directory`. Returns the written file.
    public func render(
        _ source: SourceImage,
        settings: DesqueezeSettings,
        format: OutputFormat,
        into directory: URL
    ) throws -> RenderResult {
        try autoreleasepool {
            let decoded = try decode(source, maxPixel: nil)
            let stretched = Self.desqueeze(decoded.image, settings: settings)
            let upright = Self.atOrigin(stretched.oriented(decoded.orientation))
            let size = upright.extent.size

            let metadata = MetadataNormalizer.normalized(
                decoded.properties, outputSize: size, software: Self.softwareTag
            )

            let base = source.url.deletingPathExtension().lastPathComponent
            let url = directory
                .appendingPathComponent("\(base)_\(settings.ratioLabel)")
                .appendingPathExtension(format.fileExtension)
            try? FileManager.default.removeItem(at: url)

            // Strip render + ImageIO instead of CIContext.write…Representation, which renders
            // the whole image at once: 1.8 → ≈0.8 GB peak for JPEG, 2.6 → ≈1.2 GB for HEIC
            // on a 61 MP ARW. A 16-bit bitmap is written as 10-bit HEIC by ImageIO.
            let bitmap = try renderBitmap(upright, colorSpace: decoded.colorSpace, sixteenBit: format == .heic10)
            try Self.encode(bitmap, as: format.utType, quality: format.lossyQuality, properties: metadata, to: url)
            return RenderResult(url: url, pixelSize: size)
        }
    }

    /// Filmstrip thumbnail. The embedded camera preview is fine here (aspect-fill crop).
    public nonisolated static func thumbnail(of url: URL, maxPixel: Int = 320) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }

    /// EXIF orientation from metadata only.
    public nonisolated static func orientation(of url: URL) -> CGImagePropertyOrientation {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let raw = props[kCGImagePropertyOrientation as String] as? UInt32
        else { return .up }
        return CGImagePropertyOrientation(rawValue: raw) ?? .up
    }

    /// Stored pixel size (before orientation) from metadata only.
    public nonisolated static func pixelSize(of url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let w = props[kCGImagePropertyPixelWidth as String] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight as String] as? CGFloat
        else { return nil }
        return CGSize(width: w, height: h)
    }

    /// True if UnSqueeze wrote this file (TIFF Software tag). Desqueezing it again would
    /// stretch it twice, which happens easily when a saved copy is picked a second time.
    public nonisolated static func isUnSqueezeOutput(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        else { return false }
        return tiff[kCGImagePropertyTIFFSoftware as String] as? String == softwareTag
    }

    // MARK: Strip rendering

    /// Rows per strip. Core Image decodes a RAW only for the region asked for, so peak memory
    /// follows the strip height. Measured on a 61 MP a7R V ARW desqueezed to 14256×6336
    /// (phys_footprint, as iOS counts it): 128 rows 0.45 GB, 256 rows 0.67 GB, 512 rows
    /// 1.0 GB, whole image 1.8 GB.
    static let stripRows = 128

    /// Renders `image` strip by strip into one bitmap and wraps it as a CGImage. The bitmap is
    /// the only full-size allocation (8-bit: 4 B/px, 16-bit: 8 B/px).
    func renderBitmap(_ image: CIImage, colorSpace: CGColorSpace, sixteenBit: Bool) throws -> CGImage {
        let extent = image.extent.integral
        let w = Int(extent.width), h = Int(extent.height)
        let bytesPerPixel = sixteenBit ? 8 : 4
        let rowBytes = w * bytesPerPixel
        guard w > 0, h > 0, let base = malloc(rowBytes * h) else {
            throw DesqueezeError.renderFailed("could not allocate \(w)×\(h)")
        }
        // The address crosses into the per-strip autorelease pool as an integer: a raw pointer
        // is not Sendable, and the pool's closure would otherwise "send" it.
        let address = Int(bitPattern: base)
        // Swift 6.0/6.1 (Xcode 16) treat the pool's closure as a region boundary and reject
        // capturing the actor-isolated CIImage and context. The closure runs synchronously on
        // this actor, so there is no race; newer compilers accept it without this.
        nonisolated(unsafe) let image = image
        nonisolated(unsafe) let context = context
        var y = 0
        while y < h {
            let n = min(Self.stripRows, h - y)
            let row = y
            autoreleasepool {
                let strip = UnsafeMutableRawPointer(bitPattern: address)! + row * rowBytes
                // Bitmap rows run top-down; Core Image's y runs bottom-up.
                context.render(
                    image, toBitmap: strip, rowBytes: rowBytes,
                    bounds: CGRect(x: extent.minX, y: extent.minY + CGFloat(h - row - n), width: CGFloat(w), height: CGFloat(n)),
                    format: sixteenBit ? .RGBA16 : .RGBA8, colorSpace: colorSpace
                )
            }
            y += n
        }
        // No copy: CFData takes the malloc'd bitmap and frees it with the CGImage.
        guard let data = CFDataCreateWithBytesNoCopy(
            kCFAllocatorDefault, base.assumingMemoryBound(to: UInt8.self), rowBytes * h, kCFAllocatorMalloc
        ) else {
            free(base)
            throw DesqueezeError.renderFailed("bitmap")
        }
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        if sixteenBit { info.insert(.byteOrder16Little) }
        guard let provider = CGDataProvider(data: data),
              let cg = CGImage(
                  width: w, height: h, bitsPerComponent: sixteenBit ? 16 : 8, bitsPerPixel: bytesPerPixel * 8,
                  bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: info, provider: provider,
                  decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw DesqueezeError.renderFailed("bitmap") }
        return cg
    }

    /// Encodes with ImageIO. `properties` is the image metadata.
    static func encode(_ image: CGImage, as type: UTType, quality: Double, properties: [String: Any], to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw DesqueezeError.renderFailed("no \(type.identifier) encoder")
        }
        var options = properties
        options[kCGImageDestinationLossyCompressionQuality as String] = quality
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw DesqueezeError.renderFailed("encoding \(type.identifier)") }
    }

    // MARK: Geometry on pixels

    /// Lanczos stretch in sensor space, cropped to whole pixels.
    static func desqueeze(_ image: CIImage, settings: DesqueezeSettings) -> CIImage {
        let scale = DesqueezeGeometry.sensorScale(for: settings)
        guard scale.x != 1 || scale.y != 1 else { return image }
        let target = DesqueezeGeometry.outputSensorSize(for: image.extent.size, settings: settings)

        let lanczos = CIFilter.lanczosScaleTransform()
        // Clamp first so the kernel does not pull transparent black in at the edges.
        lanczos.inputImage = image.clampedToExtent()
        lanczos.scale = Float(scale.y)
        lanczos.aspectRatio = Float(scale.x / scale.y)
        guard let output = lanczos.outputImage else { return image }
        return output.cropped(to: CGRect(origin: .zero, size: target))
    }

    static func atOrigin(_ image: CIImage) -> CIImage {
        let o = image.extent.origin
        guard o != .zero else { return image }
        return image.transformed(by: CGAffineTransform(translationX: -o.x, y: -o.y))
    }

    // MARK: Decoding (always sensor space)

    struct Decoded {
        /// Sensor-space pixels (orientation not applied), origin at zero.
        let image: CIImage
        let orientation: CGImagePropertyOrientation
        let properties: [String: Any]
        let colorSpace: CGColorSpace
        let sensorSize: CGSize
    }

    private static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    struct Probe {
        let sensorSize: CGSize
        let orientation: CGImagePropertyOrientation
        let properties: [String: Any]
    }

    /// Size and orientation from metadata, without decoding pixels.
    func probe(_ source: SourceImage) throws -> Probe {
        let name = source.url.lastPathComponent
        if source.isRAW {
            guard let raw = CIRAWFilter(imageURL: source.url) else { throw DesqueezeError.unreadableSource(name) }
            let props = CGImageSourceCreateWithURL(source.url as CFURL, nil)
                .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
            return Probe(sensorSize: raw.nativeSize, orientation: raw.orientation, properties: props)
        }
        guard let src = CGImageSourceCreateWithURL(source.url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let w = props[kCGImagePropertyPixelWidth as String] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight as String] as? CGFloat
        else { throw DesqueezeError.unreadableSource(name) }
        let orientation = (props[kCGImagePropertyOrientation as String] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        return Probe(sensorSize: CGSize(width: w, height: h), orientation: orientation, properties: props)
    }

    func decode(_ source: SourceImage, maxPixel: CGFloat?) throws -> Decoded {
        let name = source.url.lastPathComponent
        guard let imageSource = CGImageSourceCreateWithURL(source.url as CFURL, nil) else {
            throw DesqueezeError.unreadableSource(name)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] ?? [:]
        return source.isRAW
            ? try decodeRAW(source.url, name: name, properties: properties, maxPixel: maxPixel)
            : try decodeBitmap(imageSource, url: source.url, name: name, properties: properties, maxPixel: maxPixel)
    }

    private func decodeRAW(_ url: URL, name: String, properties: [String: Any], maxPixel: CGFloat?) throws -> Decoded {
        guard let raw = CIRAWFilter(imageURL: url) else { throw DesqueezeError.unreadableSource(name) }
        // CIRAWFilter applies EXIF orientation by default (a portrait a7R V frame comes out
        // 6336×9504). Take the orientation and decode upright in sensor space instead.
        let orientation = raw.orientation
        raw.orientation = .up
        let native = raw.nativeSize
        if let maxPixel, max(native.width, native.height) > maxPixel {
            raw.scaleFactor = Float(maxPixel / max(native.width, native.height))
        }
        guard let image = raw.outputImage else { throw DesqueezeError.unreadableSource(name) }
        return Decoded(
            image: Self.atOrigin(image),
            orientation: orientation,
            properties: properties,
            colorSpace: Self.displayP3,
            sensorSize: native
        )
    }

    private func decodeBitmap(
        _ imageSource: CGImageSource, url: URL, name: String, properties: [String: Any], maxPixel: CGFloat?
    ) throws -> Decoded {
        let orientation = (properties[kCGImagePropertyOrientation as String] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up

        let image: CIImage
        if let maxPixel {
            // Sensor-space downscaled decode. No transform, and never the embedded thumbnail.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: false,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel),
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
                throw DesqueezeError.unreadableSource(name)
            }
            image = CIImage(cgImage: cg)
        } else {
            guard let full = CIImage(contentsOf: url, options: [.applyOrientationProperty: false]) else {
                throw DesqueezeError.unreadableSource(name)
            }
            image = full
        }

        let width = properties[kCGImagePropertyPixelWidth as String] as? CGFloat ?? image.extent.width
        let height = properties[kCGImagePropertyPixelHeight as String] as? CGFloat ?? image.extent.height
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? Self.sRGB
        return Decoded(
            image: Self.atOrigin(image),
            orientation: orientation,
            properties: properties,
            colorSpace: colorSpace,
            sensorSize: CGSize(width: width, height: height)
        )
    }
}

