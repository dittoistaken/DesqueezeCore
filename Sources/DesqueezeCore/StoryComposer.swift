import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

/// One frame of a story, desqueezed and upright, small enough to draw on screen.
/// `aspect` comes from metadata, exactly as the final render lays it out.
public struct StoryFrame: Sendable {
    public let image: CGImage
    public let aspect: CGFloat
}

/// One frame of a story as the composer hands it to the renderer: its own desqueeze
/// (1.0 for a photo that is already desqueezed) and its reframing.
public struct StoryEntry: Sendable, Hashable {
    public var source: SourceImage
    public var settings: DesqueezeSettings
    /// -1…1 along the cropped axis, see `StoryLayout.window`.
    public var pan: CGFloat

    public init(source: SourceImage, settings: DesqueezeSettings, pan: CGFloat = 0) {
        self.source = source
        self.settings = settings
        self.pan = pan
    }

    static func list(_ sources: [SourceImage], settings: DesqueezeSettings, pans: [CGFloat]) -> [StoryEntry] {
        sources.enumerated().map { i, source in
            StoryEntry(source: source, settings: settings, pan: i < pans.count ? pans[i] : 0)
        }
    }
}

/// Story file size. Instagram shows stories at 1080×1920; 2160×3840 leaves the downscale
/// to Instagram and keeps a sharper master in Photos.
public enum StoryOutput: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case uhd, hd
    public var id: String { rawValue }
    public var size: CGSize {
        switch self {
        case .uhd: StoryLayout.canvas
        case .hd: CGSize(width: 1080, height: 1920)
        }
    }
    public var title: String { "\(Int(size.width)) × \(Int(size.height))" }
}

extension DesqueezeRenderer {
    /// A desqueezed, upright preview frame. The composer caches these and draws the story
    /// itself, so layout changes and reframing are instant instead of a re-decode.
    public func storyFrame(_ source: SourceImage, settings: DesqueezeSettings, maxPixel: CGFloat = 1000) throws -> StoryFrame {
        try autoreleasepool {
            let aspect = try storyAspect(source, settings: settings).aspect
            let decoded = try decode(source, maxPixel: maxPixel)
            let frame = Self.atOrigin(Self.desqueeze(decoded.image, settings: settings).oriented(decoded.orientation))
            guard let cg = context.createCGImage(frame, from: frame.extent, format: .RGBA8, colorSpace: Self.storyColorSpace) else {
                throw DesqueezeError.renderFailed("story frame")
            }
            return StoryFrame(image: cg, aspect: aspect)
        }
    }

    func storyAspect(_ source: SourceImage, settings: DesqueezeSettings) throws -> (aspect: CGFloat, properties: [String: Any]) {
        let probe = try probe(source)
        let out = DesqueezeGeometry.outputDisplaySize(sensorSize: probe.sensorSize, orientation: probe.orientation, settings: settings)
        return (out.width / max(1, out.height), probe.properties)
    }

    /// Small, exact preview of the story (same layout code as the final render).
    public func storyPreview(
        _ sources: [SourceImage],
        settings: DesqueezeSettings,
        layout: StoryLayout,
        pans: [CGFloat] = [],
        width: CGFloat = 540
    ) throws -> CGImage {
        try storyPreview(StoryEntry.list(sources, settings: settings, pans: pans), layout: layout, width: width)
    }

    public func storyPreview(_ entries: [StoryEntry], layout: StoryLayout, width: CGFloat = 540) throws -> CGImage {
        try autoreleasepool {
            let canvas = CGSize(width: width, height: (width * 16 / 9).rounded())
            let (image, _) = try composeStory(entries, layout: layout, canvas: canvas, maxPixel: width * 1.7)
            guard let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: Self.storyColorSpace) else {
                throw DesqueezeError.renderFailed("story preview")
            }
            return cg
        }
    }

    public func renderStory(
        _ sources: [SourceImage],
        settings: DesqueezeSettings,
        layout: StoryLayout,
        pans: [CGFloat] = [],
        output: StoryOutput = .uhd,
        into directory: URL
    ) throws -> RenderResult {
        try renderStory(StoryEntry.list(sources, settings: settings, pans: pans), layout: layout, output: output, into: directory)
    }

    /// The story as sRGB JPEG. sRGB because social apps handle P3 inconsistently.
    /// GPS is not written: a story is a public post.
    public func renderStory(
        _ entries: [StoryEntry],
        layout: StoryLayout,
        output: StoryOutput = .uhd,
        into directory: URL
    ) throws -> RenderResult {
        try autoreleasepool {
            let canvas = output.size
            // Decode only as large as the stack needs: a portrait frame in a full-width 2160 slot
            // needs its short side at 2160 px, so 3300 px on the long side covers every case.
            let maxPixel = (3300 * canvas.width / StoryLayout.canvas.width).rounded()
            let (image, firstProperties) = try composeStory(entries, layout: layout, canvas: canvas, maxPixel: maxPixel)

            var exif: [String: Any] = [
                kCGImagePropertyExifPixelXDimension as String: Int(canvas.width),
                kCGImagePropertyExifPixelYDimension as String: Int(canvas.height),
            ]
            if let firstExif = firstProperties[kCGImagePropertyExifDictionary as String] as? [String: Any],
               let date = firstExif[kCGImagePropertyExifDateTimeOriginal as String] {
                exif[kCGImagePropertyExifDateTimeOriginal as String] = date
            }
            let metadata: [String: Any] = [
                kCGImagePropertyOrientation as String: 1,
                kCGImagePropertyExifDictionary as String: exif,
                kCGImagePropertyTIFFDictionary as String: [
                    kCGImagePropertyTIFFOrientation as String: 1,
                    kCGImagePropertyTIFFSoftware as String: Self.softwareTag,
                ],
            ]

            let stamp = Int(Date().timeIntervalSince1970)
            let url = directory.appendingPathComponent("UnSqueeze_Story_\(entries.count)up_\(Int(canvas.width))_\(stamp).jpg")
            try? FileManager.default.removeItem(at: url)
            do {
                try context.writeJPEGRepresentation(
                    of: image.settingProperties(metadata), to: url, colorSpace: Self.storyColorSpace,
                    options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]
                )
            } catch {
                throw DesqueezeError.renderFailed(error.localizedDescription)
            }
            return RenderResult(url: url, pixelSize: canvas)
        }
    }

    static let storyColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Returns the composed canvas and the first source's metadata.
    func composeStory(
        _ entries: [StoryEntry],
        layout: StoryLayout,
        canvas: CGSize,
        maxPixel: CGFloat
    ) throws -> (CIImage, [String: Any]) {
        guard StoryLayout.frameCountRange.contains(entries.count) else {
            throw DesqueezeError.renderFailed("a story needs 2–5 frames, got \(entries.count)")
        }
        // Aspect ratios first, from metadata only, so the layout is known before any decode.
        var firstProperties: [String: Any] = [:]
        var aspects: [CGFloat] = []
        for (index, entry) in entries.enumerated() {
            let probed = try storyAspect(entry.source, settings: entry.settings)
            if index == 0 { firstProperties = probed.properties }
            aspects.append(probed.aspect)
        }
        let slots = layout.slots(for: aspects, canvas: canvas)
        let fill = layout.background == .black ? CIColor.black : CIColor.white
        var output = CIImage(color: fill).cropped(to: CGRect(origin: .zero, size: canvas))

        // One RAW decode at a time: each frame is rendered down to its slot-sized bitmap before
        // the next is opened. Composing all five lazily made Core Image decode them together
        // (≈2 GB peak on 61 MP files).
        for (entry, slot) in zip(entries, slots) {
            let tile: CGImage = try autoreleasepool {
                let decoded = try decode(entry.source, maxPixel: maxPixel)
                let frame = Self.atOrigin(Self.desqueeze(decoded.image, settings: entry.settings).oriented(decoded.orientation))
                let placed = Self.place(frame, in: CGRect(origin: .zero, size: slot.size), canvasHeight: slot.height, pan: entry.pan)
                guard let cg = context.createCGImage(
                    placed, from: CGRect(origin: .zero, size: slot.size), format: .RGBA16, colorSpace: Self.storyColorSpace
                ) else { throw DesqueezeError.renderFailed("story frame") }
                return cg
            }
            let y = canvas.height - slot.maxY
            output = CIImage(cgImage: tile)
                .transformed(by: CGAffineTransform(translationX: slot.minX, y: y))
                .composited(over: output)
        }
        return (output, firstProperties)
    }

    /// Aspect-fill `frame` into `slot` (top-left coordinates); see `StoryLayout.window`.
    static func place(_ frame: CIImage, in slot: CGRect, canvasHeight: CGFloat, pan: CGFloat = 0) -> CIImage {
        let size = frame.extent.size
        let (scale, window) = StoryLayout.window(frame: size, slot: slot.size, pan: pan)

        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = frame.clampedToExtent()
        lanczos.scale = Float(scale)
        lanczos.aspectRatio = 1
        let scaled = lanczos.outputImage ?? frame

        // Core Image is bottom-left origin; the window and the slot are top-left.
        let scaledHeight = size.height * scale
        let crop = CGRect(x: window.minX, y: (scaledHeight - window.maxY).rounded(), width: slot.width, height: slot.height)
        let target = CGPoint(x: slot.minX, y: canvasHeight - slot.maxY)
        return scaled.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: target.x - crop.minX, y: target.y - crop.minY))
    }
}
