import simd

/// Board camera: world ↔ screen mapping, shared by every element type.
struct Camera {
    var x: Double = 0
    var y: Double = 0
    var z: Double = 1

    static let minZoom = 0.1
    static let maxZoom = 12.0

    func worldToScreen(_ p: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2(p.x * z + x, p.y * z + y)
    }

    func screenToWorld(_ p: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2((p.x - x) / z, (p.y - y) / z)
    }

    /// Zoom while keeping `screenPoint` fixed in world space.
    func zoomed(to newZ: Double, around screenPoint: SIMD2<Double>) -> Camera {
        let clamped = min(max(newZ, Self.minZoom), Self.maxZoom)
        let world = screenToWorld(screenPoint)
        var next = self
        next.z = clamped
        next.x = screenPoint.x - world.x * clamped
        next.y = screenPoint.y - world.y * clamped
        return next
    }

    func worldToPixelMatrix() -> matrix_float4x4 {
        matrix_float4x4(columns: (
            SIMD4(Float(z), 0, 0, 0),
            SIMD4(0, Float(z), 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(Float(x), Float(y), 0, 1)
        ))
    }

    /// Zoom interpolates in log space so equal pinch gestures feel equal at any zoom level.
    static func interpolated(from: Camera, to: Camera, t: Double) -> Camera {
        let clampedTarget = min(max(to.z, minZoom), maxZoom)
        let lz0 = log(from.z), lz1 = log(clampedTarget)
        let z = exp(lz0 + (lz1 - lz0) * t)
        return Camera(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t, z: z)
    }
}
