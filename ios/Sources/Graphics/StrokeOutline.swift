import Foundation
import JavaScriptCore

/// Computes a perfect-freehand stroke outline by running the exact vendored algorithm
/// (`static/vendor/perfect-freehand/perfect-freehand.mjs`, bundled into the app as
/// `perfect-freehand.mjs`) through JavaScriptCore, instead of a hand-ported Swift
/// re-implementation.
///
/// That's deliberate, not a shortcut: the algorithm is a dense, minified routine with
/// pressure simulation, tapering, and direction-reversal handling that would be easy to
/// transcribe subtly wrong without a device to compare pixel output against — and this
/// way the native stroke shape is guaranteed byte-for-bit identical to the web client's,
/// which is the actual goal (§3 commits to *this* algorithm, not a lookalike). If this
/// ever measures as a bottleneck for very long strokes, porting to native Swift/SIMD is
/// a pure-performance follow-up that can be verified against this same engine as a
/// reference — not a blind rewrite.
final class StrokeOutline {
    static let shared = StrokeOutline()

    private let context: JSContext
    private let getStroke: JSValue

    private init() {
        let context = JSContext()!
        context.exceptionHandler = { _, exception in
            assertionFailure("perfect-freehand JS error: \(exception?.toString() ?? "?")")
        }
        // `subdirectory: nil` only matches a flat bundle layout; XcodeGen's exact folder-
        // reference-vs-group handling of `ios/Resources/` isn't verified against a real
        // build yet (no local Xcode toolchain), so fall back to a bundle-wide scan by
        // filename rather than assuming one layout and failing silently on the other.
        let resourceURL = Bundle.main.url(forResource: "perfect-freehand", withExtension: "mjs")
            ?? Bundle.main.urls(forResourcesWithExtension: "mjs", subdirectory: nil)?
                .first(where: { $0.lastPathComponent == "perfect-freehand.mjs" })
        guard let url = resourceURL, let source = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("perfect-freehand.mjs is not bundled as an app resource")
        }

        // JSContext has no ES-module loader, so `evaluateScript` can't run an `export{...}`
        // statement directly. Everything before it is plain ES2015+, which JavaScriptCore
        // runs as-is — strip just that trailing statement and ask for the local name the
        // file itself exports as `getStroke` (today's vendored copy uses `R`; see its own
        // final `export{...R as getStroke...}` line), returned as this one evaluation's
        // result so there's no reliance on cross-call global-scope persistence.
        let script: String
        if let exportRange = source.range(of: "export{") ?? source.range(of: "export {") {
            script = String(source[source.startIndex..<exportRange.lowerBound])
        } else {
            script = source
        }
        guard let fn = context.evaluateScript(script + "\nR;"), fn.isObject else {
            fatalError("""
                perfect-freehand.mjs: expected local export `R` (getStroke) not found. \
                The vendored file's minified local names changed — open it, find the \
                trailing `export{... as getStroke}` statement, and update the name used \
                here (currently `R`).
                """)
        }
        self.context = context
        self.getStroke = fn
    }

    /// `points`: `[[x, y, pressure], ...]`. Mirrors board.js's `strokeOptions`.
    func outline(points: [[Double]], size: Double, thinning: Double, smoothing: Double,
                 streamline: Double, simulatePressure: Bool, last: Bool) -> [[Double]] {
        guard !points.isEmpty else { return [] }
        let options: [String: Any] = [
            "size": size, "thinning": thinning, "smoothing": smoothing,
            "streamline": streamline, "simulatePressure": simulatePressure, "last": last,
            "start": ["cap": true, "taper": 0], "end": ["cap": true, "taper": 0],
        ]
        guard let result = getStroke.call(withArguments: [points, options]),
              let raw = result.toArray() else { return [] }
        return raw.compactMap { entry -> [Double]? in
            guard let pair = entry as? [Any] else { return nil }
            return pair.compactMap { ($0 as? NSNumber)?.doubleValue }
        }
    }
}
