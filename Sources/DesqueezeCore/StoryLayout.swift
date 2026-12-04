import CoreGraphics

/// Vertical "n-up" story: 2–5 desqueezed frames stacked in one column on a 9:16 canvas.
///
/// How frames meet the canvas is the `fit`:
/// - `whole`: nothing is cropped. If the stack is taller than the canvas, the whole column
///   narrows (black or white side bars). Four 3:2 frames at 1.5x (2.25:1) fill 2160×3840
///   exactly; five narrow the column to ≈1725 px.
/// - `fill`: full width; frames taller than the fair share are cropped to it.
/// - `scope`: every frame cropped to 2.39:1, then stacked like `whole`.
public struct StoryLayout: Sendable, Hashable, Codable {
    public static let canvas = CGSize(width: 2160, height: 3840)
    public static let frameCountRange: ClosedRange<Int> = 2...5
    public static let scopeAspect: CGFloat = 2.39
    /// `whole` trims frames by up to this fraction instead of narrowing the column: side
    /// slivers of a few pixels (e.g. four 2.25:1 frames plus hairlines) read as a mistake.
    public static let wholeTrimTolerance: CGFloat = 0.02

    public enum Fit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case whole, fill, scope
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .whole: "Full Frame"
            case .fill: "Fill"
            case .scope: "2.39:1"
            }
        }
        /// Whether frames can be cropped, so dragging one to reframe it means something.
        public var crops: Bool { self != .whole }
    }

    public enum Gap: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case none, hairline, thin, film
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .none: "None"
            case .hairline: "Hairline"
            case .thin: "Thin"
            case .film: "Film"
            }
        }
        /// Pixels at full 2160×3840.
        public var points: CGFloat {
            switch self {
            case .none: 0
            case .hairline: 4  // 2 px once Instagram scales the story to 1080 wide
            case .thin: 16
            case .film: 48
            }
        }
    }

    public enum Background: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case black, white
        public var id: String { rawValue }
        public var title: String { self == .black ? "Black" : "White" }
    }

    /// Instagram draws its profile row and reply bar over the top and bottom of a story.
    /// About 250 px of a 1080×1920 story, so 500 px at 2160×3840.
    public static let instagramSafeInset: CGFloat = 500

    public var fit: Fit
    public var gap: Gap
    public var background: Background
    public var avoidsInstagramUI: Bool

    public init(fit: Fit = .whole, gap: Gap = .hairline, background: Background = .black, avoidsInstagramUI: Bool = false) {
        self.fit = fit
        self.gap = gap
        self.background = background
        self.avoidsInstagramUI = avoidsInstagramUI
    }

    public var verticalInset: CGFloat { avoidsInstagramUI ? Self.instagramSafeInset : 0 }

    /// Frame rectangles in top-left-origin canvas coordinates, top to bottom, in whole pixels.
    /// `aspects` are width / height of each desqueezed, upright frame.
    public func slots(for aspects: [CGFloat], canvas: CGSize = StoryLayout.canvas) -> [CGRect] {
        guard !aspects.isEmpty else { return [] }
        let scale = canvas.width / Self.canvas.width
        let gap = (self.gap.points * scale).rounded()
        let inset = verticalInset * scale
        let count = CGFloat(aspects.count)
        let usable = canvas.height - 2 * inset - gap * (count - 1)
        var width = canvas.width
        var heights: [CGFloat]

        switch fit {
        case .fill:
            let maxSlot = (usable / count).rounded(.down)
            heights = aspects.map { aspect in
                min(aspect > 0 ? (width / aspect).rounded() : maxSlot, maxSlot)
            }
        case .whole, .scope:
            let shapes = aspects.map { aspect in
                fit == .scope || aspect <= 0 ? Self.scopeAspect : aspect
            }
            let natural = shapes.reduce(0) { $0 + width / $1 }
            let k = min(1, usable / natural)
            if k >= 1 - Self.wholeTrimTolerance {
                heights = shapes.map { (width / $0 * k).rounded() }
            } else {
                width = (width * k).rounded(.down)
                heights = shapes.map { (width / $0).rounded() }
            }
            // Rounding can overshoot by a pixel or two; take them from the tallest frames.
            while heights.reduce(0, +) > usable, let tallest = heights.indices.max(by: { heights[$0] < heights[$1] }) {
                heights[tallest] -= 1
            }
        }

        let x = ((canvas.width - width) / 2).rounded()
        let total = heights.reduce(0, +) + gap * (count - 1)
        var y = ((canvas.height - total) / 2).rounded()
        return heights.map { h in
            defer { y += h + gap }
            return CGRect(x: x, y: y, width: width, height: h)
        }
    }

    /// Aspect-fill of a frame into a slot: the scale to apply to the frame, and the visible
    /// window in the scaled frame (top-left origin, whole pixels). `pan` in -1…1 slides the
    /// image along whichever axis overflows, positive moving it right or down; 0 is centred.
    /// Shared by the renderer and the on-screen preview so both crop identically.
    public static func window(frame size: CGSize, slot: CGSize, pan: CGFloat) -> (scale: CGFloat, window: CGRect) {
        let scale = max(slot.width / size.width, slot.height / size.height)
        let excessX = max(0, size.width * scale - slot.width)
        let excessY = max(0, size.height * scale - slot.height)
        let shift = 1 - min(1, max(-1, pan))
        return (scale, CGRect(
            x: (excessX / 2 * shift).rounded(),
            y: (excessY / 2 * shift).rounded(),
            width: slot.width, height: slot.height
        ))
    }
}
