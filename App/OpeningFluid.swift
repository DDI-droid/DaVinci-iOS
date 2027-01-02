import Foundation
import simd

/// The point transport and motion from opening-fluid.js, in its 1366 by 1024 design coordinates.
struct OpeningFluid {
    private struct Splash {
        let first: Int, last: Int
        let radius: Float, out: SIMD2<Float>, at: SIMD2<Float>, lands: Float
    }

    private struct Letter {
        let radius: Float, center: SIMD2<Float>
        let disc: [SIMD2<Float>], goal: [SIMD2<Float>]
        var start: [SIMD2<Float>] = []
        var rise: Float = 0, leaves: Float = 0, lands: Float = 0
        var small: [Splash] = []
    }

    private let letters: [Letter]
    private let whole: Float
    private static let hit: Float = 0.34
    private static let golden: Float = 2.39996323

    /// One array of sampled positions per non-space letter, with the origin at the title's centre.
    init(goals: [[SIMD2<Float>]]) {
        var letters: [Letter] = goals.filter { !$0.isEmpty }.map { goal in
            let n = goal.count
            let center = goal.reduce(SIMD2<Float>.zero, +) / Float(n)
            let radius = sqrt(Float(n) * 9 / .pi)
            let disc = (0..<n).map { i -> SIMD2<Float> in
                let r = radius * sqrt((Float(i) + 0.5) / Float(n))
                let a = Float(i) * Self.golden
                return SIMD2(r * cos(a), r * sin(a))
            }
            let transported = Self.transport(disc.map { $0 + center }, to: goal, iterations: 60)
            return Letter(radius: radius, center: center, disc: disc, goal: transported)
        }
        let count = letters.reduce(0) { $0 + $1.disc.count }
        let whole = sqrt(Float(count) * 9 / .pi)
        let reach = max(letters.map { abs($0.center.x) }.max() ?? 0, 0.0001)
        var home: [SIMD2<Float>] = []
        for (i, letter) in letters.enumerated() {
            let u = 0.74 * letter.center.x / reach
            let v = ([-0.62, 0.08, 0.66] as [Float])[i % 3] * sqrt(max(0, 1 - u * u))
            home.append(contentsOf: letter.disc.map { $0 * 0.85 + SIMD2(u * whole, v * whole) })
        }
        let start = (0..<count).map { i -> SIMD2<Float> in
            let r = whole * sqrt((Float(i) + 0.5) / Float(count))
            let a = Float(i) * Self.golden
            return SIMD2(r * cos(a), r * sin(a))
        }
        let moved = Self.transport(start, to: home, iterations: 40)
        var free = Array(repeating: true, count: count)
        var assigned: [SIMD2<Float>] = []
        for target in home {
            var best = 0, near = Float.greatestFiniteMagnitude
            for i in moved.indices where free[i] {
                let distance = simd_length_squared(moved[i] - target)
                if distance < near { best = i; near = distance }
            }
            free[best] = false
            assigned.append(start[best])
        }
        var state: UInt32 = 20270102
        func random() -> Float {
            state = state &* 1664525 &+ 1013904223
            return Float(Double(state) / 4294967296)
        }
        var offset = 0
        for i in letters.indices {
            let n = letters[i].disc.count
            letters[i].start = Array(assigned[offset..<(offset + n)])
            offset += n
            let side = abs(letters[i].center.x) / reach
            let up = ([-1, 0.12, 1] as [Float])[i % 3]
            letters[i].rise = up * (80 + 60 * random()) * (0.75 + 0.25 * side)
            letters[i].leaves = Self.hit + 0.05
            letters[i].lands = letters[i].leaves + 0.46 + 0.16 * side + 0.04 * random()
            let center = letters[i].center, rise = letters[i].rise, radius = letters[i].radius, lands = letters[i].lands
            for (k, span) in [(Float(0.72), Float(0.88)), (Float(0.88), Float(1))].enumerated() {
                let angle = atan2(rise, center.x) + (k == 0 ? -0.7 : 0.9) * (random() + 0.4)
                let distance = 130 + 150 * random()
                letters[i].small.append(Splash(first: Int(span.0 * Float(n)), last: Int(span.1 * Float(n)),
                    radius: radius * sqrt(span.1 - span.0),
                    out: SIMD2(center.x * 0.9 + distance * cos(angle), center.y + distance * 0.85 * sin(angle)),
                    at: SIMD2(cos(angle) * radius * 0.95, sin(angle) * radius * 0.95),
                    lands: lands + 0.07 + 0.10 * Float(k)))
            }
        }
        self.letters = letters
        self.whole = whole
    }

    private static func transport(_ source: [SIMD2<Float>], to goal: [SIMD2<Float>], iterations: Int) -> [SIMD2<Float>] {
        var x = source
        var by = Array(x.indices), to = Array(goal.indices)
        for k in 0..<iterations {
            let fraction = (Float(k) * 0.61803399).truncatingRemainder(dividingBy: 1)
            let direction = SIMD2<Float>(cos(fraction * .pi), sin(fraction * .pi))
            by.sort { simd_dot(x[$0], direction) < simd_dot(x[$1], direction) }
            to.sort { simd_dot(goal[$0], direction) < simd_dot(goal[$1], direction) }
            for j in by.indices {
                let index = by[j]
                let difference = simd_dot(goal[to[j]] - x[index], direction) * 0.9
                x[index] += difference * direction
            }
        }
        return x
    }

    private static func clamp(_ x: Float) -> Float { min(1, max(0, x)) }
    private static func ease(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = clamp((x - a) / (b - a))
        return t * t * t * (t * (6 * t - 15) + 10)
    }
    private static func out(_ x: Float) -> Float { 1 - pow(1 - clamp(x), 2.1) }

    /// Each point's x, y and Gaussian sigma, ready for the Metal field pass.
    func points(at t: Float) -> [SIMD3<Float>] {
        guard whole > 0 else { return [] }
        let fall = Self.ease(0, Self.hit, t), since = t - Self.hit
        let press = since > 0 ? sin(Float.pi * Self.clamp(since / 0.22)) : 0
        let size = 0.12 + 0.88 * pow(fall, 1.6) + 0.16 * press
        let drop = -250 * pow(1 - fall, 1.5)
        var result: [SIMD3<Float>] = []
        for letter in letters {
            let go1 = Self.clamp((t - letter.leaves) / (letter.lands - letter.leaves)), landed = t - letter.lands
            let wobble: Float = landed > 0 ? 0.16 * exp(-5.5 * landed) * sin(20 * landed) : 0
            let breaks = Self.ease(0, 0.06, go1) * (1 - Self.ease(0.25, 0.6, go1)), starts = letter.lands + 0.06
            let sigma = 5.4 + 3.4 * breaks - 2.1 * Self.ease(starts + 0.25, starts + 0.75, t)
            for i in letter.disc.indices {
                let d = letter.disc[i], w = letter.start[i]
                let lag = 0.07 * (1 - simd_length(w) / whole), g = Self.clamp((go1 - lag) / (1 - lag))
                let e = Self.out(g), own = Self.ease(0.02, 0.46, g)
                var x = letter.center.x * e + w.x * size * (1 - own) + d.x * own * (1 + wobble)
                var y = letter.center.y * e + letter.rise * 1.1 * sin(.pi * g) + (w.y * size + drop) * (1 - own) + d.y * own * (1 - wobble)
                for splash in letter.small where i >= splash.first && i < splash.last {
                    let u = Self.clamp((t - letter.leaves) / (splash.lands - letter.leaves)), v = 4 * u * (1 - u)
                    let m = Self.out(u * 1.4), b = Self.ease(0.35, 1, u)
                    let position = (splash.out * v + (letter.center + splash.at) * b * b) / max(1, v + b * b) * m
                    let r = splash.radius * sqrt((Float(i - splash.first) + 0.5) / Float(splash.last - splash.first))
                    let angle = Float(i) * Self.golden
                    let f = Self.ease(0, 0.3, u) * (1 - Self.ease(splash.lands - 0.05, splash.lands + 0.3, t))
                    x += (position.x + r * cos(angle) - x) * f
                    y += (position.y + r * sin(angle) - y) * f
                }
                let goal = letter.goal[i]
                let way = simd_length(goal - letter.center - d) / letter.radius
                let blend = Self.ease(starts, starts + 0.55 + 0.16 * Self.clamp(way), t)
                result.append(SIMD3(x + (goal.x - x) * blend, y + (goal.y - y) * blend, sigma))
            }
        }
        return result
    }
}
