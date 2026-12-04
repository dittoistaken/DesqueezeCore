import CoreGraphics
import ImageIO

/// Pure geometry of a desqueeze. No pixels are touched here, so every rule is unit tested.
///
/// Desqueezing stretches the squeezed axis by the ratio. It never shrinks the other
/// axis, because shrinking throws away sensor resolution.
public enum DesqueezeGeometry {
    /// Stretch factors in sensor space.
    public static func sensorScale(for settings: DesqueezeSettings) -> (x: CGFloat, y: CGFloat) {
        let r = CGFloat(settings.clampedRatio)
        switch settings.axis {
        case .horizontal: return (r, 1)
        case .vertical: return (1, r)
        }
    }

    /// True for EXIF orientations 5–8, where display X is sensor Y.
    public static func swapsAxes(_ orientation: CGImagePropertyOrientation) -> Bool {
        switch orientation {
        case .left, .right, .leftMirrored, .rightMirrored: true
        default: false
        }
    }

    /// Stretch factors for an image that has already been rotated for display.
    public static func displayScale(
        for settings: DesqueezeSettings,
        orientation: CGImagePropertyOrientation
    ) -> (x: CGFloat, y: CGFloat) {
        let s = sensorScale(for: settings)
        return swapsAxes(orientation) ? (s.y, s.x) : s
    }

    /// Output pixel size in sensor space, rounded to whole pixels.
    public static func outputSensorSize(for sensorSize: CGSize, settings: DesqueezeSettings) -> CGSize {
        let s = sensorScale(for: settings)
        return CGSize(
            width: (sensorSize.width * s.x).rounded(),
            height: (sensorSize.height * s.y).rounded()
        )
    }

    /// Whether an edited version already contains a desqueeze at `ratio`. `aspectChange` is
    /// its upright aspect divided by the original's; a desqueeze changes it by exactly the
    /// ratio (or its inverse for a portrait frame or a Vertiscope). Crops rarely land on
    /// that value, and 1.0 (no lens) never matches.
    public static func looksDesqueezed(aspectChange: Double?, ratio: Double, tolerance: Double = 0.02) -> Bool {
        guard let q = aspectChange, q > 0, q.isFinite, ratio > 1.01 else { return false }
        return abs(max(q, 1 / q) - ratio) < tolerance
    }

    /// Output pixel size as the viewer sees it (orientation applied).
    public static func outputDisplaySize(
        sensorSize: CGSize,
        orientation: CGImagePropertyOrientation,
        settings: DesqueezeSettings
    ) -> CGSize {
        let out = outputSensorSize(for: sensorSize, settings: settings)
        return swapsAxes(orientation) ? CGSize(width: out.height, height: out.width) : out
    }
}
