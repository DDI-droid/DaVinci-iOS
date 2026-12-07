import UIKit
import simd

/// Drives `Camera` from raw finger touches — fingers pan/pinch-zoom, the Pencil draws elsewhere.
/// Ported from board.js's touch state machine, run natively so there's no WebView/JS round trip.
final class CameraGestureController {
    private struct TrackedTouch {
        var x: Double, y: Double
        let sx: Double, sy: Double // start position, for the pan-slop check
    }

    private struct Gesture {
        let t0: CFTimeInterval
        var maxTouches: Int
        var moved = false
        var suspended = false
        let cameraAtStart: Camera // for the palm-suspend revert, never rebased
        var camera0: Camera       // rebased on each touch count change
        var centroid0 = SIMD2<Double>(0, 0)
        var distance0: Double = 0
    }

    private static let panSlop: Double = 7
    private static let tapMaxSeconds: CFTimeInterval = 0.38
    private static let suspendRevertWindow: CFTimeInterval = 0.45

    private(set) var camera: Camera
    var onCameraChange: ((Camera) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    private var touches: [UITouch: TrackedTouch] = [:]
    private var gesture: Gesture?

    init(camera: Camera = Camera()) {
        self.camera = camera
    }

    /// Callers should not forward touches here while the Pencil is already drawing.
    func touchesBegan(_ newTouches: Set<UITouch>, in view: UIView) {
        for touch in newTouches {
            let p = touch.location(in: view)
            touches[touch] = TrackedTouch(x: p.x, y: p.y, sx: p.x, sy: p.y)
        }
        if var g = gesture {
            g.maxTouches = max(g.maxTouches, touches.count)
            gesture = g
        } else {
            gesture = Gesture(t0: CACurrentMediaTime(), maxTouches: touches.count,
                               cameraAtStart: camera, camera0: camera)
        }
        rebase()
    }

    func touchesMoved(_ moved: Set<UITouch>, in view: UIView) {
        for touch in moved {
            guard touches[touch] != nil else { continue }
            let p = touch.location(in: view)
            touches[touch]?.x = p.x
            touches[touch]?.y = p.y
        }
        guard var g = gesture, !g.suspended else { return }

        if !g.moved {
            let maxDistance = touches.values.map { hypot($0.x - $0.sx, $0.y - $0.sy) }.max() ?? 0
            if maxDistance < Self.panSlop { return }
            g.moved = true
            gesture = g
            rebase()
            return
        }

        let pts = Array(touches.values)
        guard !pts.isEmpty else { return }
        let centroid = pts.reduce(SIMD2<Double>(0, 0)) { $0 + SIMD2($1.x, $1.y) } / Double(pts.count)

        var z = g.camera0.z
        if pts.count >= 2, g.distance0 > 0 {
            let distance = hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y)
            z = min(max(g.camera0.z * (distance / g.distance0), Camera.minZoom), Camera.maxZoom)
        }
        // Re-anchors the rebase-time centroid's world point at the current centroid/zoom.
        let worldAtRebase = g.camera0.screenToWorld(g.centroid0)
        var next = g.camera0
        next.z = z
        next.x = centroid.x - worldAtRebase.x * z
        next.y = centroid.y - worldAtRebase.y * z
        camera = next
        onCameraChange?(camera)
    }

    func touchesEnded(_ ended: Set<UITouch>, cancelled: Bool) {
        for touch in ended { touches.removeValue(forKey: touch) }
        guard touches.isEmpty else { return }
        defer { gesture = nil }
        guard let g = gesture, !cancelled, !g.moved, !g.suspended else { return }
        guard CACurrentMediaTime() - g.t0 < Self.tapMaxSeconds else { return }
        if g.maxTouches == 2 { onUndo?() }
        else if g.maxTouches == 3 { onRedo?() }
    }

    /// Freezes the gesture, and reverts a too-recent pan — likely a palm landing just before the tip.
    func suspendForPencilDown() {
        guard var g = gesture else { return }
        g.suspended = true
        if g.moved, CACurrentMediaTime() - g.t0 < Self.suspendRevertWindow {
            camera = g.cameraAtStart
            onCameraChange?(camera)
        }
        gesture = g
    }

    private func rebase() {
        guard var g = gesture else { return }
        let pts = Array(touches.values)
        guard !pts.isEmpty else { return }
        g.centroid0 = pts.reduce(SIMD2<Double>(0, 0)) { $0 + SIMD2($1.x, $1.y) } / Double(pts.count)
        g.distance0 = pts.count >= 2 ? hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y) : 0
        g.camera0 = camera
        gesture = g
    }
}
