import Foundation
import UniformTypeIdentifiers

/// Which sensor axis the anamorphic lens compressed.
///
/// Axes are always in *sensor* space, never in display space: a camera held
/// vertically still squeezes along the sensor's long side. The renderer
/// desqueezes before it applies the EXIF orientation, so a portrait frame is
/// stretched along the correct axis.
public enum SqueezeAxis: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Normal mounting: the lens squeezes the horizontal field, so sensor X is stretched.
    case horizontal
    /// Vertiscope: the lens is rotated 90° and squeezes the vertical field, so sensor Y is stretched.
    case vertical

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .horizontal: "Horizontal"
        case .vertical: "Vertiscope"
        }
    }
}

/// Everything that determines the geometry of one desqueeze.
public struct DesqueezeSettings: Codable, Sendable, Hashable {
    public static let ratioRange: ClosedRange<Double> = 1.0...2.5
    public static let customRatioRange: ClosedRange<Double> = 1.10...2.20

    /// Squeeze factor of the lens (1.33, 1.5, 2.0 …). Always read through `clampedRatio`.
    public var ratio: Double
    public var axis: SqueezeAxis

    public init(ratio: Double, axis: SqueezeAxis = .horizontal) {
        self.ratio = ratio
        self.axis = axis
    }

    public var clampedRatio: Double {
        guard ratio.isFinite else { return 1 }
        return min(max(ratio, Self.ratioRange.lowerBound), Self.ratioRange.upperBound)
    }

    /// "1.50x"; locale independent so a Turkish device does not print "1,50x".
    public var ratioLabel: String { Self.label(for: clampedRatio) }

    public static func label(for ratio: Double) -> String {
        String(format: "%.2fx", locale: Locale(identifier: "en_US_POSIX"), ratio)
    }
}

/// Common squeeze factors, with lens families that use them as examples.
public struct AnamorphicPreset: Identifiable, Sendable, Hashable {
    public let ratio: Double
    public let examples: String

    public var id: Double { ratio }
    public var label: String { DesqueezeSettings.label(for: ratio) }

    public static let all: [AnamorphicPreset] = [
        AnamorphicPreset(ratio: 1.33, examples: "Sirui · SLR Magic"),
        AnamorphicPreset(ratio: 1.50, examples: "Laowa Nanomorph"),
        AnamorphicPreset(ratio: 1.60, examples: "Sirui Venus · Saturn"),
        AnamorphicPreset(ratio: 1.80, examples: "Cooke Anamorphic/i FF"),
        AnamorphicPreset(ratio: 2.00, examples: "Atlas Orion · DZOFilm Pavo"),
    ]

    public static func matching(_ ratio: Double) -> AnamorphicPreset? {
        all.first { abs($0.ratio - ratio) < 0.0001 }
    }
}

/// Files the app writes. Both can be the rendered output of a Photos edit.
///
/// There is no DNG option: ImageIO cannot write DNG (CGImageDestinationCopyTypeIdentifiers
/// does not list com.adobe.raw-image), and a "desqueezed DNG" would no longer be
/// raw sensor data anyway.
public enum OutputFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case jpeg
    case heic10

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jpeg: "JPEG"
        case .heic10: "HEIC 10-bit"
        }
    }

    public var detail: String {
        switch self {
        case .jpeg: "8-bit · quality 95 · opens anywhere"
        case .heic10: "10-bit · smaller · more grading headroom"
        }
    }

    public var utType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .heic10: .heic
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .heic10: "heic"
        }
    }

    var lossyQuality: Double {
        switch self {
        case .jpeg: 0.95
        case .heic10: 0.90
        }
    }
}

/// A file on local disk that the renderer can read.
public struct SourceImage: Sendable, Hashable {
    public let url: URL
    public let isRAW: Bool

    public init(url: URL, isRAW: Bool) {
        self.url = url
        self.isRAW = isRAW
    }

    public init(url: URL) {
        self.init(url: url, isRAW: Self.isRAW(url: url))
    }

    private static let rawExtensions: Set<String> = [
        "arw", "srf", "sr2", "dng", "cr2", "cr3", "crw", "nef", "nrw", "raf",
        "orf", "rw2", "pef", "srw", "x3f", "3fr", "iiq", "erf", "raw", "rwl",
    ]

    public static func isRAW(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if rawExtensions.contains(ext) { return true }
        return UTType(filenameExtension: ext)?.conforms(to: .rawImage) ?? false
    }

    public static func isRAW(typeIdentifier: String) -> Bool {
        UTType(typeIdentifier)?.conforms(to: .rawImage) ?? false
    }
}
