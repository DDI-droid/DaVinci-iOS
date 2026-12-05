import simd

/// Turns a perfect-freehand outline (a closed polygon of `[x, y]` points) into a
/// triangle mesh — the Metal-side equivalent of board.js's `outlinePath`, which draws
/// quadratic Béziers through the *midpoints* of consecutive outline points. That
/// midpoint-Bézier step is specifically what gives the soft ink look rather than a
/// faceted polygon (§3), so it's reproduced here before triangulating, not skipped.
enum StrokeTessellator {
    /// Line segments to flatten each quadratic Bézier span into.
    private static let segmentsPerCurve = 6

    static func triangulate(outline: [[Double]]) -> [SIMD2<Float>] {
        if outline.count >= 3 {
            return fanTriangulate(smoothedPolygon(outline))
        }
        if outline.count == 1 {
            return dot(at: outline[0])
        }
        return []
    }

    /// Mirrors `outlinePath`: `moveTo(mid(p0,p1))`; for each i, `quadraticCurveTo(p[i],
    /// mid(p[i], p[i+1]))`, wrapping back to the start.
    private static func smoothedPolygon(_ outline: [[Double]]) -> [SIMD2<Float>] {
        let n = outline.count
        func pt(_ i: Int) -> SIMD2<Double> {
            let p = outline[i % n]
            return SIMD2(p[0], p[1])
        }
        func mid(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SIMD2<Double> { (a + b) * 0.5 }

        var result: [SIMD2<Float>] = []
        var current = mid(pt(0), pt(1))
        result.append(SIMD2(Float(current.x), Float(current.y)))
        for i in 1...n {
            let control = pt(i)
            let end = mid(control, pt(i + 1))
            for s in 1...segmentsPerCurve {
                let t = Double(s) / Double(segmentsPerCurve)
                // De Casteljau for a quadratic Bézier: current -> control -> end.
                let a = current + (control - current) * t
                let b = control + (end - control) * t
                let point = a + (b - a) * t
                result.append(SIMD2(Float(point.x), Float(point.y)))
            }
            current = end
        }
        return result
    }

    /// Fan triangulation from the polygon's centroid — valid because perfect-freehand
    /// outlines are simple (non-self-intersecting) polygons.
    private static func fanTriangulate(_ polygon: [SIMD2<Float>]) -> [SIMD2<Float>] {
        guard polygon.count >= 3 else { return [] }
        var centroid = SIMD2<Float>(0, 0)
        for p in polygon { centroid += p }
        centroid /= Float(polygon.count)

        var triangles: [SIMD2<Float>] = []
        triangles.reserveCapacity(polygon.count * 3)
        for i in 0..<polygon.count {
            triangles.append(centroid)
            triangles.append(polygon[i])
            triangles.append(polygon[(i + 1) % polygon.count])
        }
        return triangles
    }

    /// A single-point stroke (a tap) still needs to show something — a small filled
    /// circle, matching the dot perfect-freehand itself produces for a one-point input.
    private static func dot(at point: [Double]) -> [SIMD2<Float>] {
        let center = SIMD2<Float>(Float(point[0]), Float(point[1]))
        let radius: Float = 1.0
        let segments = 12
        var triangles: [SIMD2<Float>] = []
        for i in 0..<segments {
            let a = Float(i) / Float(segments) * 2 * Float.pi
            let b = Float(i + 1) / Float(segments) * 2 * Float.pi
            triangles.append(center)
            triangles.append(center + SIMD2(cos(a), sin(a)) * radius)
            triangles.append(center + SIMD2(cos(b), sin(b)) * radius)
        }
        return triangles
    }
}
