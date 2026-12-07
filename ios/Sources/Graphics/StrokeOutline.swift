import Foundation
import JavaScriptCore

/// Runs the exact vendored perfect-freehand.mjs algorithm via JavaScriptCore, so native
/// stroke shape stays identical to the web client's instead of a re-ported approximation.
final class StrokeOutline {
    static let shared = StrokeOutline()

    private let context: JSContext
    private let getStroke: JSValue

    private init() {
        let context = JSContext()!
        context.exceptionHandler = { _, exception in
            assertionFailure("perfect-freehand JS error: \(exception?.toString() ?? "?")")
        }
        // Not yet verified against a real Xcode build which bundle layout applies.
        let resourceURL = Bundle.main.url(forResource: "perfect-freehand", withExtension: "mjs")
            ?? Bundle.main.urls(forResourcesWithExtension: "mjs", subdirectory: nil)?
                .first(where: { $0.lastPathComponent == "perfect-freehand.mjs" })
        guard let url = resourceURL, let source = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("perfect-freehand.mjs is not bundled as an app resource")
        }

        // JSContext has no ES-module loader, so strip the trailing `export{...}` statement.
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

    /// `points`: `[[x, y, pressure], ...]`.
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
