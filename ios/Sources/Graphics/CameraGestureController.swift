import UIKit
import simd

/// Drives `Camera` from raw finger touches — fingers pan/pinch-zoom, the Pencil draws
/// (handled separately by whatever owns ink; see `InkMetalView`). This is a direct port
/// of board.js's own touch state machine (`_touchDown`/`_touchMove`/`_touchUp`/
/// `_suspendGesture` — same `PAN_SLOP`, same tap window, same palm handling), run
/// natively so there is zero WebView/JS round trip between a finger moving and the
/// camera matrix updating. That round-trip removal is the actual "dream-like" win over
/// the current system — this does *not* add map-style momentum/inertia: board.js has
/// none, deliberately (a drawing surface's camera should be instantaneous and 1:1; a
/// stroke you're mid-way through positioning shouldn't keep sliding after you let go).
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
        let cameraAtStart: Camera      // for the palm-suspend revert, never rebased
        var camera0: Camera            // rebased on each touch count change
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

    /// Call only for non-Pencil touches. If the Pencil is already drawing, board.js
    /// drops a new finger touch entirely (`if (this.action?.type === 'pen') return`) —
    /// callers should simply not forward touches here while that's true, rather than
    /// this type needing to know about ink state itself.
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
        // The world point under the gesture's *rebase-time* centroid, re-anchored at the
        // *current* centroid and the new zoom — board.js's exact composition of pan and
        // pinch (`wx/wy` from `g.c0`/`g.cam0`, then `setCamera(c.x - wx*z, ...)`).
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

    /// Call when a Pencil touch begins while this controller already has active finger
    /// touches — board.js's `_suspendGesture`: freeze the gesture (further finger
    /// movement is ignored until all fingers lift), and if a pan had *just* started
    /// (within the same short window board.js uses), revert it — that pan was almost
    /// certainly a palm landing an instant before the tip, not an intended gesture.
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
