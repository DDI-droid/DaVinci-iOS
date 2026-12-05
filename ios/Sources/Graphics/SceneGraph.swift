import Foundation

/// Who created an element — recorded for provenance, never gated (design doc §0/§2:
/// the user's strokes and the agent's are peers in one scene graph).
enum ElementAuthor: Equatable {
    case user
    case agent
}

/// What may be done to an element directly on the canvas.
struct ElementCapabilities: OptionSet {
    let rawValue: Int
    static let move   = ElementCapabilities(rawValue: 1 << 0)
    static let resize = ElementCapabilities(rawValue: 1 << 1)
    static let rotate = ElementCapabilities(rawValue: 1 << 2)
    static let delete = ElementCapabilities(rawValue: 1 << 3)
    static let edit   = ElementCapabilities(rawValue: 1 << 4)
    static let all: ElementCapabilities = [.move, .resize, .rotate, .delete, .edit]
}

/// A single `[x, y, pressure]` sample, in the coordinate space the element itself is
/// defined in (view-pixel space today — there's no camera yet; see `InkMetalView`).
struct InkPoint {
    var x: Double
    var y: Double
    var pressure: Double
}

/// §3's ink tool — mirrors board.js's `strokeOptions`/`s.tool`.
enum InkTool: String {
    case pen, highlighter, eraser
}

struct InkStyle {
    var tool: InkTool
    var size: Double
    var colorIndex: Int   // palette.js owns the actual color mapping today
    var simulatePressure: Bool
}

/// The per-type payload (design doc §2: "a `type` string selects a renderer and a props
/// schema"). An enum, not a runtime type registry, while there is exactly one real
/// element type — Swift's exhaustiveness checking is the right tool here. §6/§7/§9 add
/// their own cases as they land; each is a new case, never a parallel system next to
/// this one.
enum ElementProps {
    case ink(points: [InkPoint], style: InkStyle)
}

/// §2's base record: one shape, any content type.
final class SceneElement {
    let id: UUID
    var zIndex: Double           // fractional index (tldraw-style) — never renumbered on insert
    var capabilities: ElementCapabilities
    let author: ElementAuthor
    var props: ElementProps

    init(id: UUID = UUID(), zIndex: Double, capabilities: ElementCapabilities,
         author: ElementAuthor, props: ElementProps) {
        self.id = id
        self.zIndex = zIndex
        self.capabilities = capabilities
        self.author = author
        self.props = props
    }
}

/// The board's scene graph: committed elements, in z-order. A spatial index (§2's
/// RBush-equivalent) is a later addition once element count makes O(n) hit-testing
/// actually show up on a profile — not needed yet for a handful of ink strokes.
final class SceneGraph {
    private(set) var elements: [UUID: SceneElement] = [:]
    private var nextZIndex: Double = 1

    @discardableResult
    func add(_ props: ElementProps, author: ElementAuthor,
             capabilities: ElementCapabilities = .all) -> SceneElement {
        let element = SceneElement(zIndex: nextZIndex, capabilities: capabilities,
                                    author: author, props: props)
        nextZIndex += 1
        elements[element.id] = element
        return element
    }

    func remove(_ id: UUID) {
        elements.removeValue(forKey: id)
    }

    var sortedByZ: [SceneElement] {
        elements.values.sorted { $0.zIndex < $1.zIndex }
    }
}
