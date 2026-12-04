import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DesqueezeCore

/// End-to-end: write a real file, render it, read the result back.
///
/// The test frame is a white ellipse that a 1.5x lens would have squeezed. After a correct
/// desqueeze it must be a circle. The axis, the ratio and the orientation order all have
/// to be right for that to hold.
@Suite("Renderer")
struct RendererTests {
    let work: URL

    init() throws {
        work = FileManager.default.temporaryDirectory
            .appendingPathComponent("DesqueezeCoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    /// Sensor-space 600×400 black frame with a white ellipse of `ellipse` size, centred.
    func makeSqueezedJPEG(ellipse: CGSize, orientation: Int, name: String) throws -> URL {
        let w = 600, h = 400
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fillEllipse(in: CGRect(
            x: (CGFloat(w) - ellipse.width) / 2, y: (CGFloat(h) - ellipse.height) / 2,
            width: ellipse.width, height: ellipse.height
        ))
        let url = work.appendingPathComponent(name)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 1.0,
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFOrientation: orientation, kCGImagePropertyTIFFMake: "SONY"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 3.37, kCGImagePropertyGPSLatitudeRef: "S"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: "Test 1.5x"],
        ]
        CGImageDestinationAddImage(dest, ctx.makeImage()!, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    /// Bounding box of bright pixels, in display space (the way a viewer draws the file).
    func brightBox(_ url: URL) throws -> CGSize {
        let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h)
        let ctx = CGContext(
            data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h { for x in 0..<w where px[y * w + x] > 128 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        return CGSize(width: maxX - minX + 1, height: maxY - minY + 1)
    }

    func properties(_ url: URL) throws -> [String: Any] {
        let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
    }

    func expectCircle(_ box: CGSize, diameter: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(box.width - diameter) <= 4, "width \(box.width)", sourceLocation: sourceLocation)
        #expect(abs(box.height - diameter) <= 4, "height \(box.height)", sourceLocation: sourceLocation)
    }

    @Test func horizontalLandscapeBecomesCircle() async throws {
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 200, height: 300), orientation: 1, name: "h1.jpg")
        let out = try await DesqueezeRenderer().render(
            SourceImage(url: src), settings: .init(ratio: 1.5, axis: .horizontal), format: .jpeg, into: work
        )
        #expect(out.pixelSize == CGSize(width: 900, height: 400))
        expectCircle(try brightBox(out.url), diameter: 300)
    }

    @Test func portraitFrameIsStretchedOnSensorAxis() async throws {
        // EXIF 6 = camera held vertically. Gemini's engine rotated first and then
        // stretched display X. Here it has to be display Y.
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 200, height: 300), orientation: 6, name: "h6.jpg")
        let out = try await DesqueezeRenderer().render(
            SourceImage(url: src), settings: .init(ratio: 1.5, axis: .horizontal), format: .jpeg, into: work
        )
        #expect(out.pixelSize == CGSize(width: 400, height: 900))
        expectCircle(try brightBox(out.url), diameter: 300)
    }

    @Test func vertiscopeBecomesCircle() async throws {
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 300, height: 200), orientation: 1, name: "v1.jpg")
        let out = try await DesqueezeRenderer().render(
            SourceImage(url: src), settings: .init(ratio: 1.5, axis: .vertical), format: .jpeg, into: work
        )
        #expect(out.pixelSize == CGSize(width: 600, height: 600))
        expectCircle(try brightBox(out.url), diameter: 300)
    }

    @Test(arguments: OutputFormat.allCases)
    func outputKeepsMetadataAndIsUpright(_ format: OutputFormat) async throws {
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 200, height: 300), orientation: 6, name: "m-\(format).jpg")
        let out = try await DesqueezeRenderer().render(
            SourceImage(url: src), settings: .init(ratio: 1.5), format: format, into: work
        )
        #expect(out.url.pathExtension == format.fileExtension)
        let p = try properties(out.url)
        #expect(p[kCGImagePropertyOrientation as String] as? Int ?? 1 == 1)
        #expect(p[kCGImagePropertyPixelWidth as String] as? Int == 400)
        #expect(p[kCGImagePropertyPixelHeight as String] as? Int == 900)
        let exif = p[kCGImagePropertyExifDictionary as String] as? [String: Any]
        #expect(exif?[kCGImagePropertyExifLensModel as String] as? String == "Test 1.5x")
        #expect(exif?[kCGImagePropertyExifPixelXDimension as String] as? Int == 400)
        let gps = p[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        #expect(gps?[kCGImagePropertyGPSLatitude as String] as? Double == 3.37)
        let tiff = p[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        #expect(tiff?[kCGImagePropertyTIFFSoftware as String] as? String == "UnSqueeze")
        if format == .heic10 {
            #expect(p[kCGImagePropertyDepth as String] as? Int == 10)
        }
    }

    @Test func previewIsUprightAndSqueezed() async throws {
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 200, height: 300), orientation: 6, name: "p.jpg")
        let preview = try await DesqueezeRenderer().preview(of: SourceImage(url: src), maxPixel: 300)
        #expect(preview.orientation == .right)
        #expect(preview.sensorSize == CGSize(width: 600, height: 400))
        #expect(preview.image.width == 200 && preview.image.height == 300)
        let k = DesqueezeGeometry.displayScale(for: .init(ratio: 1.5), orientation: preview.orientation)
        #expect(k.x == 1 && k.y == 1.5)
    }

    @Test func ownOutputIsRecognised() async throws {
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 200, height: 300), orientation: 1, name: "own.jpg")
        #expect(!DesqueezeRenderer.isUnSqueezeOutput(src))
        let out = try await DesqueezeRenderer().render(SourceImage(url: src), settings: .init(ratio: 1.5), format: .jpeg, into: work)
        #expect(DesqueezeRenderer.isUnSqueezeOutput(out.url))
    }

    @Test func thumbnailIsSmall() throws {
        let src = try makeSqueezedJPEG(ellipse: CGSize(width: 200, height: 300), orientation: 1, name: "t.jpg")
        let thumb = try #require(DesqueezeRenderer.thumbnail(of: src, maxPixel: 120))
        #expect(max(thumb.width, thumb.height) <= 120)
    }

    @Test func unreadableSourceThrows() async throws {
        let bogus = work.appendingPathComponent("nope.jpg")
        try Data("not an image".utf8).write(to: bogus)
        await #expect(throws: DesqueezeError.self) {
            try await DesqueezeRenderer().render(SourceImage(url: bogus), settings: .init(ratio: 1.5), format: .jpeg, into: work)
        }
    }

    /// Real a7R V file. Set UNSQUEEZE_RAW_SAMPLE to a portrait ARW (EXIF 6 or 8) to run it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNSQUEEZE_RAW_SAMPLE"] != nil))
    func realPortraitARW() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["UNSQUEEZE_RAW_SAMPLE"])
        let source = SourceImage(url: URL(fileURLWithPath: path))
        #expect(source.isRAW)
        let renderer = DesqueezeRenderer()
        let preview = try await renderer.preview(of: source)
        let out = try await renderer.render(source, settings: .init(ratio: 1.5), format: .jpeg, into: work)
        let expected = DesqueezeGeometry.outputDisplaySize(
            sensorSize: preview.sensorSize, orientation: preview.orientation, settings: .init(ratio: 1.5)
        )
        #expect(out.pixelSize == expected)
        let p = try properties(out.url)
        #expect(p[kCGImagePropertyPixelWidth as String] as? Int == Int(expected.width))
        #expect(p[kCGImagePropertyPixelHeight as String] as? Int == Int(expected.height))
        let tiff = p[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        #expect(tiff?[kCGImagePropertyTIFFMake as String] as? String == "SONY")
    }
}

/// Peak memory of one full-resolution render, as iOS counts it (phys_footprint, GPU included).
/// UNSQUEEZE_MEM_SAMPLE=<ARW> UNSQUEEZE_MEM_FORMAT=jpeg|heic10 swift test --filter memoryFootprint
/// Run one format per process: the peak is per process.
@Test(.enabled(if: ProcessInfo.processInfo.environment["UNSQUEEZE_MEM_SAMPLE"] != nil))
func memoryFootprint() async throws {
    let env = ProcessInfo.processInfo.environment
    let source = SourceImage(url: URL(fileURLWithPath: try #require(env["UNSQUEEZE_MEM_SAMPLE"])))
    let format = env["UNSQUEEZE_MEM_FORMAT"].flatMap(OutputFormat.init(rawValue:)) ?? .jpeg
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("Mem-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    let before = footprint()
    let start = Date()
    let out = try await DesqueezeRenderer().render(source, settings: .init(ratio: 1.5), format: format, into: work)
    let after = footprint()
    print(String(format: "memory %@ %@: baseline %.2f GB, peak %.2f GB, %.1f s, %dx%d",
                 format.rawValue, source.url.lastPathComponent,
                 Double(before.current) / 1e9, Double(after.peak) / 1e9, Date().timeIntervalSince(start),
                 Int(out.pixelSize.width), Int(out.pixelSize.height)))
}

private func footprint() -> (current: UInt64, peak: UInt64) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return (0, 0) }
    return (info.phys_footprint, info.ledger_phys_footprint_peak > 0 ? UInt64(info.ledger_phys_footprint_peak) : info.phys_footprint)
}

/// The strip renderer must match a whole-image Core Image render: no seams at strip edges
/// (Lanczos reads across them), same colour, same orientation.
@Test func stripRenderMatchesWholeRender() async throws {
    // 1200×800 detailed pattern: fine checker + gradient, so seams and shifts would show.
    let w = 1200, h = 800
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for y in stride(from: 0, to: h, by: 3) {
        for x in stride(from: 0, to: w, by: 3) {
            let on = ((x / 3) + (y / 3)) % 2 == 0
            let red: CGFloat = on ? CGFloat(x) / CGFloat(w) : 0.1
            let green: CGFloat = on ? 0.9 : CGFloat(y) / CGFloat(h)
            ctx.setFillColor(red: red, green: green, blue: 0.4, alpha: 1)
            ctx.fill(CGRect(x: x, y: y, width: 3, height: 3))
        }
    }
    let source = CIImage(cgImage: ctx.makeImage()!)
    let image = DesqueezeRenderer.desqueeze(source, settings: .init(ratio: 1.5)).oriented(.right)
    // Not sent anywhere concurrently; Swift 6.0/6.1 would otherwise reject passing it to the actor.
    nonisolated(unsafe) let upright = DesqueezeRenderer.atOrigin(image)
    let space = CGColorSpace(name: CGColorSpace.displayP3)!

    let strips = try await DesqueezeRenderer().renderBitmap(upright, colorSpace: space, sixteenBit: false)
    let whole = CIContext().createCGImage(upright, from: upright.extent, format: .RGBA8, colorSpace: space)!
    #expect(strips.width == whole.width && strips.height == whole.height)
    #expect(strips.height > 3 * DesqueezeRenderer.stripRows)  // several strip edges are crossed

    func pixels(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let c = CGContext(data: &out, width: image.width, height: image.height, bitsPerComponent: 8,
                          bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return out
    }
    let a = pixels(strips), b = pixels(whole)
    var maxDiff = 0
    for i in 0..<a.count where i % 4 != 3 { maxDiff = max(maxDiff, abs(Int(a[i]) - Int(b[i]))) }
    #expect(maxDiff <= 1)
}
