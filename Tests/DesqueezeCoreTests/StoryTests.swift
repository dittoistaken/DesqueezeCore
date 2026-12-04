import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DesqueezeCore

@Suite("Story layout")
struct StoryLayoutTests {
    let scope: CGFloat = 2.39

    func expectStacked(_ slots: [CGRect], gap: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) {
        for (a, b) in zip(slots, slots.dropFirst()) {
            #expect(b.minY - a.maxY == gap, sourceLocation: sourceLocation)
        }
        for s in slots {
            #expect(s.minX == 0 && s.width == StoryLayout.canvas.width, sourceLocation: sourceLocation)
            #expect(s.minY >= 0 && s.maxY <= StoryLayout.canvas.height, sourceLocation: sourceLocation)
            #expect(s.height == s.height.rounded() && s.minY == s.minY.rounded(), sourceLocation: sourceLocation)
        }
    }

    @Test func fourScopeFramesFitUncropped() {
        let slots = StoryLayout(fit: .fill, gap: .thin).slots(for: Array(repeating: scope, count: 4))
        #expect(slots.map(\.height) == Array(repeating: 904, count: 4))  // 2160 / 2.39
        expectStacked(slots, gap: 16)
        // Centred vertically
        #expect(abs(slots[0].minY - (StoryLayout.canvas.height - slots[3].maxY)) <= 1)
    }

    @Test func fiveScopeFramesShareTheHeight() {
        let slots = StoryLayout(fit: .fill, gap: .thin).slots(for: Array(repeating: scope, count: 5))
        // floor((3840 - 4 × 16) / 5) = 755 < 904, so every frame is trimmed to 755.
        #expect(slots.map(\.height) == Array(repeating: 755, count: 5))
        expectStacked(slots, gap: 16)
    }

    @Test func instagramSafeZoneIsKeptClear() {
        let layout = StoryLayout(fit: .fill, gap: .film, avoidsInstagramUI: true)
        for count in StoryLayout.frameCountRange {
            let slots = layout.slots(for: Array(repeating: scope, count: count))
            #expect(slots.first!.minY >= StoryLayout.instagramSafeInset)
            #expect(slots.last!.maxY <= StoryLayout.canvas.height - StoryLayout.instagramSafeInset)
            expectStacked(slots, gap: 48)
        }
    }

    @Test func portraitFrameIsCappedNotStretched() {
        let slots = StoryLayout(fit: .fill, gap: .none).slots(for: [scope, 2.0 / 3.0, scope])
        #expect(slots[1].height == (StoryLayout.canvas.height / 3).rounded(.down))
        #expect(slots[0].height == 904)
        expectStacked(slots, gap: 0)
    }

    /// a7R V 3:2 at 1.5x.
    let anamorphic: CGFloat = 2.25

    @Test func fourAnamorphicFramesFillTheCanvasExactly() {
        let slots = StoryLayout(fit: .whole, gap: .none).slots(for: Array(repeating: anamorphic, count: 4))
        #expect(slots == (0..<4).map { CGRect(x: 0, y: CGFloat($0) * 960, width: 2160, height: 960) })
    }

    @Test func hairlinesTrimInsteadOfLeavingSlivers() {
        // 4 × 960 + 3 × 4 overshoots by 12 px: trim the frames, keep the full width.
        let slots = StoryLayout(fit: .whole, gap: .hairline).slots(for: Array(repeating: anamorphic, count: 4))
        #expect(slots.allSatisfy { $0.minX == 0 && $0.width == 2160 })
        #expect(slots.map(\.height).reduce(0, +) + 12 <= 3840)
        #expect(slots.allSatisfy { $0.height >= 960 * (1 - StoryLayout.wholeTrimTolerance) })
    }

    @Test func fiveFullFramesNarrowTheColumnWithoutCropping() {
        let slots = StoryLayout(fit: .whole, gap: .hairline).slots(for: Array(repeating: anamorphic, count: 5))
        let width = slots[0].width
        #expect(width < 2160 && width > 1700)
        for s in slots {
            #expect(s.width == width)
            #expect(s.minX == ((2160 - width) / 2).rounded())
            #expect(abs(s.width / s.height - anamorphic) < 0.005)  // within a pixel: nothing cropped
        }
        for (a, b) in zip(slots, slots.dropFirst()) { #expect(b.minY - a.maxY == 4) }
        #expect(slots.first!.minY >= 0 && slots.last!.maxY <= 3840)
    }

    @Test func scopeCropsEveryFrameTo239() {
        for count in StoryLayout.frameCountRange {
            let slots = StoryLayout(fit: .scope, gap: .film).slots(for: Array(([anamorphic, 2.0 / 3.0, 1.5, anamorphic, anamorphic] as [CGFloat]).prefix(count)))
            for s in slots { #expect(abs(s.width / s.height - StoryLayout.scopeAspect) < 0.01) }
            #expect(slots.first!.minY >= 0 && slots.last!.maxY <= 3840)
        }
    }

    @Test func panSlidesTheWindowAlongTheOverflowingAxis() {
        let frame = CGSize(width: 2250, height: 1000)
        let slot = CGSize(width: 2390, height: 1000)  // wider than the frame: overflows vertically
        let centre = StoryLayout.window(frame: frame, slot: slot, pan: 0)
        let down = StoryLayout.window(frame: frame, slot: slot, pan: 1)
        let up = StoryLayout.window(frame: frame, slot: slot, pan: -1)
        let excess = (frame.height * centre.scale - slot.height).rounded()
        #expect(centre.window.minX == 0 && down.window.minX == 0)
        #expect(down.window.minY == 0)              // image moved down: its top shows
        #expect(up.window.minY == excess)           // image moved up: its bottom shows
        #expect(abs(centre.window.minY - excess / 2) <= 1)
        #expect(StoryLayout.window(frame: frame, slot: slot, pan: 5) == down)  // clamped
    }

    @Test func previewCanvasScalesProportionally() {
        let full = StoryLayout(fit: .fill, gap: .film).slots(for: Array(repeating: scope, count: 4))
        let small = StoryLayout(fit: .fill, gap: .film).slots(for: Array(repeating: scope, count: 4), canvas: CGSize(width: 540, height: 960))
        for (f, s) in zip(full, small) {
            #expect(abs(f.height / 4 - s.height) <= 1)
            #expect(abs(f.minY / 4 - s.minY) <= 2)
        }
    }
}

@Suite("Story render")
struct StoryRenderTests {
    let work: URL

    init() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("StoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    /// 600×400 sensor frame with a 200×300 white ellipse: a circle squeezed 1.5x.
    func squeezed(_ name: String, orientation: Int = 1) throws -> SourceImage {
        let ctx = CGContext(
            data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        ctx.setFillColor(gray: 0.15, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 200, y: 50, width: 200, height: 300))
        let url = work.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [
            kCGImageDestinationLossyCompressionQuality: 1.0,
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 3.37, kCGImagePropertyGPSLatitudeRef: "S"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:20 09:00:00"],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return SourceImage(url: url)
    }

    struct Gray {
        let width: Int, height: Int, px: [UInt8]
        init(_ url: URL) throws {
            let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
            width = image.width; height = image.height
            var buffer = [UInt8](repeating: 0, count: width * height)
            let ctx = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            px = buffer  // row 0 = top
        }
        func value(_ x: Int, _ y: Int) -> UInt8 { px[y * width + x] }
        /// Bright-pixel bounding box inside a top-left rect.
        func brightBox(in r: CGRect) -> CGSize {
            var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
            for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) where value(x, y) > 200 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            } }
            return maxX < 0 ? .zero : CGSize(width: maxX - minX + 1, height: maxY - minY + 1)
        }
    }

    @Test func threeUpHasACircleInEverySlot() async throws {
        let sources = try (0..<3).map { try squeezed("s\($0).jpg") }
        let layout = StoryLayout(gap: .film)
        let out = try await DesqueezeRenderer().renderStory(sources, settings: .init(ratio: 1.5), layout: layout, into: work)
        #expect(out.pixelSize == StoryLayout.canvas)

        let image = try Gray(out.url)
        #expect(image.width == 2160 && image.height == 3840)
        // Desqueezed frame is 900×400 (2.25:1); scaled to 2160 wide the circle is 720 px.
        let slots = layout.slots(for: Array(repeating: 2.25, count: 3))
        for slot in slots {
            let box = image.brightBox(in: slot)
            #expect(abs(box.width - 720) <= 8, "width \(box.width)")
            #expect(abs(box.height - 720) <= 8, "height \(box.height)")
        }
        // The film gap between slots is background black.
        #expect(image.value(1080, Int(slots[0].maxY) + 24) < 10)
    }

    @Test func storyDropsGPSAndIsTagged() async throws {
        let sources = try [squeezed("a.jpg"), squeezed("b.jpg", orientation: 6)]
        let out = try await DesqueezeRenderer().renderStory(sources, settings: .init(ratio: 1.5), layout: .init(), into: work)
        let src = try #require(CGImageSourceCreateWithURL(out.url as CFURL, nil))
        let p = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
        #expect(p[kCGImagePropertyGPSDictionary as String] == nil)
        let tiff = p[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        #expect(tiff?[kCGImagePropertyTIFFSoftware as String] as? String == "UnSqueeze")
        let exif = p[kCGImagePropertyExifDictionary as String] as? [String: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:11:20 09:00:00")
        #expect(DesqueezeRenderer.isUnSqueezeOutput(out.url))
    }

    @Test func whiteBackground() async throws {
        let sources = try [squeezed("w1.jpg"), squeezed("w2.jpg")]
        let out = try await DesqueezeRenderer().renderStory(
            sources, settings: .init(ratio: 1.5), layout: .init(background: .white), into: work
        )
        let image = try Gray(out.url)
        #expect(image.value(5, 5) > 245)
    }

    @Test func previewMatchesCanvasShape() async throws {
        let sources = try (0..<4).map { try squeezed("p\($0).jpg") }
        let preview = try await DesqueezeRenderer().storyPreview(sources, settings: .init(ratio: 1.5), layout: .init())
        #expect(preview.width == 540 && preview.height == 960)
    }

    @Test(arguments: [1, 6])
    func wrongFrameCountThrows(_ count: Int) async throws {
        let sources = try (0..<count).map { try squeezed("c\(count)-\($0).jpg") }
        await #expect(throws: DesqueezeError.self) {
            try await DesqueezeRenderer().renderStory(sources, settings: .init(ratio: 1.5), layout: .init(), into: work)
        }
    }
}

/// Real files: UNSQUEEZE_STORY_SAMPLES="a.ARW:b.ARW:…" (2–5), output copied to UNSQUEEZE_STORY_OUT.
/// Optional UNSQUEEZE_STORY_FIT (whole | fill | scope) and UNSQUEEZE_STORY_GAP (none | hairline | thin | film).
@Test(.enabled(if: ProcessInfo.processInfo.environment["UNSQUEEZE_STORY_SAMPLES"] != nil))
func realStory() async throws {
    let env = ProcessInfo.processInfo.environment
    let sources = try #require(env["UNSQUEEZE_STORY_SAMPLES"]).split(separator: ":").map { SourceImage(url: URL(fileURLWithPath: String($0))) }
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("RealStory-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    let start = Date()
    let layout = StoryLayout(
        fit: env["UNSQUEEZE_STORY_FIT"].flatMap(StoryLayout.Fit.init(rawValue:)) ?? .whole,
        gap: env["UNSQUEEZE_STORY_GAP"].flatMap(StoryLayout.Gap.init(rawValue:)) ?? .hairline
    )
    let out = try await DesqueezeRenderer().renderStory(sources, settings: .init(ratio: 1.5), layout: layout, into: work)
    print("story \(sources.count)-up \(layout.fit.rawValue)/\(layout.gap.rawValue) rendered in \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
    #expect(out.pixelSize == StoryLayout.canvas)
    if let dest = env["UNSQUEEZE_STORY_OUT"] {
        try? FileManager.default.removeItem(atPath: dest)
        try FileManager.default.copyItem(at: out.url, to: URL(fileURLWithPath: dest))
    }
}

@Test func placeHonoursPan() throws {
    // 400×100: left half white, right half black. A 100×100 slot sees only a quarter.
    let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
    let black = CIImage(color: .black).cropped(to: CGRect(x: 200, y: 0, width: 200, height: 100))
    let frame = white.composited(over: black)
    let ctx = CIContext()
    func centreValue(_ pan: CGFloat) -> UInt8 {
        let placed = DesqueezeRenderer.place(frame, in: CGRect(x: 0, y: 0, width: 100, height: 100), canvasHeight: 100, pan: pan)
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(placed, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 50, y: 50, width: 1, height: 1),
                   format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px[0]
    }
    #expect(centreValue(1) > 245)   // image pushed right: its white left edge shows
    #expect(centreValue(-1) < 10)   // pushed left: black right edge
}

@Suite("Story entries")
struct StoryEntryTests {
    /// 600×400 frame with a 200×300 ellipse: a circle squeezed 1.5x.
    func squeezed(_ name: String, in dir: URL) throws -> SourceImage {
        let ctx = CGContext(
            data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        ctx.setFillColor(gray: 0.15, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 200, y: 50, width: 200, height: 300))
        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
        return SourceImage(url: url)
    }

    func workDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StoryEntry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func eachFrameKeepsItsOwnRatio() async throws {
        let dir = try workDir()
        let a = try squeezed("a.jpg", in: dir), b = try squeezed("b.jpg", in: dir)
        let r = DesqueezeRenderer()
        // Already-desqueezed frame at 1.0 stays 1.5:1; the squeezed one opens to 2.25:1.
        let flat = try await r.storyFrame(a, settings: .init(ratio: 1.0))
        let wide = try await r.storyFrame(b, settings: .init(ratio: 1.5))
        #expect(abs(flat.aspect - 1.5) < 0.001)
        #expect(abs(wide.aspect - 2.25) < 0.001)

        let layout = StoryLayout(fit: .whole, gap: .none)
        let out = try await r.renderStory(
            [StoryEntry(source: a, settings: .init(ratio: 1.0)), StoryEntry(source: b, settings: .init(ratio: 1.5))],
            layout: layout, into: dir
        )
        let slots = layout.slots(for: [1.5, 2.25])
        #expect(slots.map(\.height) == [1440, 960])
        #expect(out.pixelSize == StoryLayout.canvas)
    }

    @Test func hdOutputIs1080x1920() async throws {
        let dir = try workDir()
        let sources = try (0..<3).map { try squeezed("s\($0).jpg", in: dir) }
        let out = try await DesqueezeRenderer().renderStory(
            sources.map { StoryEntry(source: $0, settings: .init(ratio: 1.5)) }, layout: .init(), output: .hd, into: dir
        )
        let src = CGImageSourceCreateWithURL(out.url as CFURL, nil)!
        let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        #expect(image.width == 1080 && image.height == 1920)
        #expect(out.url.lastPathComponent.contains("_1080_"))
    }
}
