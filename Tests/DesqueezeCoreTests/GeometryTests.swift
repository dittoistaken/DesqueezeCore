import Foundation
import CoreGraphics
import ImageIO
import Testing
@testable import DesqueezeCore

@Suite("Geometry")
struct GeometryTests {
    let a7rv = CGSize(width: 9504, height: 6336)

    @Test func horizontalStretchesSensorX() {
        let s = DesqueezeSettings(ratio: 1.5, axis: .horizontal)
        #expect(DesqueezeGeometry.outputSensorSize(for: a7rv, settings: s) == CGSize(width: 14256, height: 6336))
    }

    @Test func vertiscopeStretchesSensorY() {
        // Gemini's version did Y ÷ ratio, which gives the same aspect as horizontal mode.
        let s = DesqueezeSettings(ratio: 1.5, axis: .vertical)
        #expect(DesqueezeGeometry.outputSensorSize(for: a7rv, settings: s) == CGSize(width: 9504, height: 9504))
    }

    @Test func horizontalAndVertiscopeDifferInAspect() {
        let h = DesqueezeGeometry.outputSensorSize(for: a7rv, settings: .init(ratio: 1.5, axis: .horizontal))
        let v = DesqueezeGeometry.outputSensorSize(for: a7rv, settings: .init(ratio: 1.5, axis: .vertical))
        #expect(h.width / h.height != v.width / v.height)
    }

    @Test func portraitFrameStaysOnSensorAxis() {
        // Camera held vertically (EXIF 6): the squeeze is still along the sensor's long side,
        // which is the *display* height.
        let s = DesqueezeSettings(ratio: 1.5, axis: .horizontal)
        #expect(DesqueezeGeometry.outputDisplaySize(sensorSize: a7rv, orientation: .right, settings: s)
            == CGSize(width: 6336, height: 14256))
        let k = DesqueezeGeometry.displayScale(for: s, orientation: .right)
        #expect(k.x == 1 && k.y == 1.5)
    }

    @Test(arguments: [CGImagePropertyOrientation.up, .down, .upMirrored, .downMirrored])
    func nonRotatingOrientationsKeepAxes(_ o: CGImagePropertyOrientation) {
        #expect(!DesqueezeGeometry.swapsAxes(o))
        let k = DesqueezeGeometry.displayScale(for: .init(ratio: 2, axis: .horizontal), orientation: o)
        #expect(k.x == 2 && k.y == 1)
    }

    @Test(arguments: [CGImagePropertyOrientation.left, .right, .leftMirrored, .rightMirrored])
    func rotatingOrientationsSwapAxes(_ o: CGImagePropertyOrientation) {
        #expect(DesqueezeGeometry.swapsAxes(o))
    }

    @Test func oddRatiosRoundToWholePixels() {
        let s = DesqueezeSettings(ratio: 1.33, axis: .horizontal)
        // 9504 × 1.33 = 12640.32
        #expect(DesqueezeGeometry.outputSensorSize(for: a7rv, settings: s).width == 12640)
    }

    @Test func ratioIsClamped() {
        #expect(DesqueezeSettings(ratio: 9).clampedRatio == DesqueezeSettings.ratioRange.upperBound)
        #expect(DesqueezeSettings(ratio: 0.2).clampedRatio == 1)
        #expect(DesqueezeSettings(ratio: .nan).clampedRatio == 1)
    }

    @Test func labelIgnoresDeviceLocale() {
        #expect(DesqueezeSettings(ratio: 1.5).ratioLabel == "1.50x")
    }

    @Test func rawDetection() {
        #expect(SourceImage.isRAW(url: URL(fileURLWithPath: "/x/KYR03492.ARW")))
        #expect(SourceImage.isRAW(url: URL(fileURLWithPath: "/x/a.dng")))
        #expect(!SourceImage.isRAW(url: URL(fileURLWithPath: "/x/a.jpg")))
        #expect(!SourceImage.isRAW(url: URL(fileURLWithPath: "/x/a.HEIC")))
        #expect(SourceImage.isRAW(typeIdentifier: "com.sony.arw-raw-image"))
        #expect(!SourceImage.isRAW(typeIdentifier: "public.jpeg"))
    }

    @Test func alreadyDesqueezedEditIsRecognised() {
        // Landscape 3:2 desqueezed 1.5x: aspect 1.5 → 2.25. Portrait: 0.667 → 0.444.
        #expect(DesqueezeGeometry.looksDesqueezed(aspectChange: 2.25 / 1.5, ratio: 1.5))
        #expect(DesqueezeGeometry.looksDesqueezed(aspectChange: (4.0 / 9.0) / (2.0 / 3.0), ratio: 1.5))
        // A plain edit (no change), a scope crop, another lens, no lens, nothing known.
        #expect(!DesqueezeGeometry.looksDesqueezed(aspectChange: 1.0, ratio: 1.5))
        #expect(!DesqueezeGeometry.looksDesqueezed(aspectChange: 2.39 / 1.5, ratio: 1.5))
        #expect(!DesqueezeGeometry.looksDesqueezed(aspectChange: 1.5, ratio: 1.33))
        #expect(!DesqueezeGeometry.looksDesqueezed(aspectChange: 1.0, ratio: 1.0))
        #expect(!DesqueezeGeometry.looksDesqueezed(aspectChange: nil, ratio: 1.5))
    }
}
