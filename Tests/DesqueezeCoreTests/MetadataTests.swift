import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DesqueezeCore

@Suite("Metadata")
struct MetadataTests {
    let source: [String: Any] = [
        kCGImagePropertyOrientation as String: 6,
        kCGImagePropertyPixelWidth as String: 9504,
        kCGImagePropertyPixelHeight as String: 6336,
        kCGImagePropertyProfileName as String: "sRGB IEC61966-2.1",
        "{PictureStyle}": ["Style": 1],
        kCGImagePropertyTIFFDictionary as String: [
            kCGImagePropertyTIFFOrientation as String: 6,
            kCGImagePropertyTIFFMake as String: "SONY",
            kCGImagePropertyTIFFModel as String: "ILCE-7RM5",
        ],
        kCGImagePropertyExifDictionary as String: [
            kCGImagePropertyExifPixelXDimension as String: 9504,
            kCGImagePropertyExifPixelYDimension as String: 6336,
            kCGImagePropertyExifLensModel as String: "Laowa Nanomorph 35mm",
            kCGImagePropertyExifDateTimeOriginal as String: "2026:11:27 10:00:00",
        ],
        kCGImagePropertyGPSDictionary as String: [
            kCGImagePropertyGPSLatitude as String: 3.37,
            kCGImagePropertyGPSLatitudeRef as String: "S",
        ],
    ]

    var normalized: [String: Any] {
        MetadataNormalizer.normalized(source, outputSize: CGSize(width: 6336, height: 14256), software: "UnSqueeze")
    }

    func dict(_ key: CFString) -> [String: Any] {
        normalized[key as String] as? [String: Any] ?? [:]
    }

    @Test func orientationIsResetEverywhere() {
        #expect(normalized[kCGImagePropertyOrientation as String] as? Int == 1)
        #expect(dict(kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFOrientation as String] as? Int == 1)
    }

    @Test func exifDimensionsFollowOutput() {
        let exif = dict(kCGImagePropertyExifDictionary)
        #expect(exif[kCGImagePropertyExifPixelXDimension as String] as? Int == 6336)
        #expect(exif[kCGImagePropertyExifPixelYDimension as String] as? Int == 14256)
    }

    @Test func standardMetadataSurvives() {
        #expect(dict(kCGImagePropertyGPSDictionary)[kCGImagePropertyGPSLatitude as String] as? Double == 3.37)
        #expect(dict(kCGImagePropertyExifDictionary)[kCGImagePropertyExifLensModel as String] as? String == "Laowa Nanomorph 35mm")
        #expect(dict(kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFModel as String] as? String == "ILCE-7RM5")
        #expect(dict(kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFSoftware as String] as? String == "UnSqueeze")
    }

    @Test func staleAndVendorKeysAreDropped() {
        #expect(normalized[kCGImagePropertyPixelWidth as String] == nil)
        #expect(normalized[kCGImagePropertyPixelHeight as String] == nil)
        #expect(normalized[kCGImagePropertyProfileName as String] == nil)
        #expect(normalized["{PictureStyle}"] == nil)
    }

    @Test func emptySourceStillGetsOrientationAndSize() {
        let out = MetadataNormalizer.normalized([:], outputSize: CGSize(width: 10, height: 20), software: "UnSqueeze")
        #expect(out[kCGImagePropertyOrientation as String] as? Int == 1)
        let exif = out[kCGImagePropertyExifDictionary as String] as? [String: Any]
        #expect(exif?[kCGImagePropertyExifPixelYDimension as String] as? Int == 20)
    }
}
