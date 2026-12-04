import CoreGraphics
import Foundation
import ImageIO

/// Builds the metadata written into a desqueezed file.
///
/// - Pixels are baked upright, so Orientation (top level and TIFF) becomes 1.
///   Otherwise Photos and Lightroom would rotate the image a second time.
/// - EXIF PixelX/YDimension are set to the new size. ImageIO does not update them
///   in JPEG and would leave the squeezed width in place.
/// - Only standard dictionaries are kept: EXIF, EXIF Aux, GPS, TIFF, IPTC. Vendor
///   blocks (`{PictureStyle}`, MakerNote, `{DNG}`, `{Raw}`) describe the RAW file,
///   not the rendered image, and are dropped.
public enum MetadataNormalizer {
    static let preservedDictionaries: [String] = [
        kCGImagePropertyExifDictionary as String,
        kCGImagePropertyExifAuxDictionary as String,
        kCGImagePropertyGPSDictionary as String,
        kCGImagePropertyTIFFDictionary as String,
        kCGImagePropertyIPTCDictionary as String,
    ]

    static let preservedScalars: [String] = [
        kCGImagePropertyDPIWidth as String,
        kCGImagePropertyDPIHeight as String,
    ]

    public static func normalized(
        _ source: [String: Any],
        outputSize: CGSize,
        software: String
    ) -> [String: Any] {
        var out: [String: Any] = [:]
        for key in preservedDictionaries + preservedScalars {
            if let value = source[key] { out[key] = value }
        }

        out[kCGImagePropertyOrientation as String] = 1

        var tiff = out[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation as String] = 1
        tiff[kCGImagePropertyTIFFSoftware as String] = software
        out[kCGImagePropertyTIFFDictionary as String] = tiff

        var exif = out[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension as String] = Int(outputSize.width)
        exif[kCGImagePropertyExifPixelYDimension as String] = Int(outputSize.height)
        // Sony writes MakerNote into EXIF. It describes the RAW; ImageIO cannot carry it reliably.
        exif.removeValue(forKey: kCGImagePropertyExifMakerNote as String)
        out[kCGImagePropertyExifDictionary as String] = exif

        return out
    }
}
