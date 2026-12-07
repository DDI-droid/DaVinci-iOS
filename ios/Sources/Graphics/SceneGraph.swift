import Foundation

/// Who created an element — recorded for provenance, never gated.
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

/// A single `[x, y, pressure]` sample, in world space.
struct InkPoint {
    var x: Double
    var y: Double
    var pressure: Double
}

enum InkTool: String {
    case pen, highlighter, eraser
}

struct InkStyle {
    var tool: InkTool
    var size: Double
    var colorIndex: Int // palette.js owns the actual color mapping today
    var simulatePressure: Bool
}

/// The per-type payload. New element types add a case here, not a parallel system.
enum ElementProps {
    case ink(points: [InkPoint], style: InkStyle)
}

final class SceneElement {
    let id: UUID
    var zIndex: Double // fractional (tldraw-style), never renumbered on insert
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

/// The board's scene graph: committed elements, in z-order.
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
