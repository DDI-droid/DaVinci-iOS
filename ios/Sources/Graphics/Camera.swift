import simd

/// The board's camera: world ↔ screen mapping. One camera, meant to be shared by every
/// native element type eventually (ink today; 3D/sculpt/chart/streamed later) — not an
/// ink-specific concept, the same way §2's scene graph is one graph for every element
/// type. A value type on purpose: cheap to snapshot (gesture math below needs a
/// "camera at gesture start" and a "camera at last rebase" simultaneously) and cheap to
/// interpolate.
struct Camera {
    var x: Double = 0      // screen-space offset of world origin
    var y: Double = 0
    var z: Double = 1      // zoom: world-to-screen scale

    // Matches board.js's MIN_ZOOM/MAX_ZOOM exactly — same board, same limits, whichever
    // engine renders it.
    static let minZoom = 0.1
    static let maxZoom = 12.0

    func worldToScreen(_ p: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2(p.x * z + x, p.y * z + y)
    }

    func screenToWorld(_ p: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2((p.x - x) / z, (p.y - y) / z)
    }

    /// Zoom while keeping `screenPoint` fixed in world space — board.js's `zoomAt`
    /// anchoring (a pinch stays centered under your fingers; a scroll-wheel zoom stays
    /// centered under the cursor).
    func zoomed(to newZ: Double, around screenPoint: SIMD2<Double>) -> Camera {
        let clamped = min(max(newZ, Self.minZoom), Self.maxZoom)
        let world = screenToWorld(screenPoint)
        var next = self
        next.z = clamped
        next.x = screenPoint.x - world.x * clamped
        next.y = screenPoint.y - world.y * clamped
        return next
    }

    /// The Metal clip-space transform for this camera, to compose with the view's fixed
    /// pixel→clip step (`InkMetalView.pixelToClipTransform`).
    func worldToPixelMatrix() -> matrix_float4x4 {
        matrix_float4x4(columns: (
            SIMD4(Float(z), 0, 0, 0),
            SIMD4(0, Float(z), 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(Float(x), Float(y), 0, 1)
        ))
    }

    /// board.js's `animateTo`: zoom interpolates in *log* space, so a pinch from
    /// 1×→2× and one from 2×→4× feel like the same amount of zooming, not the same
    /// raw scale delta. Not wired to anything yet — zoom-to-fit (`cameraForRect`) is a
    /// documented follow-up, not half-built here.
    static func interpolated(from: Camera, to: Camera, t: Double) -> Camera {
        let clampedTarget = min(max(to.z, minZoom), maxZoom)
        let lz0 = log(from.z), lz1 = log(clampedTarget)
        let z = exp(lz0 + (lz1 - lz0) * t)
        return Camera(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t, z: z)
    }
}
