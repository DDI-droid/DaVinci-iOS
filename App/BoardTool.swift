import DaVinciBridge
import PencilKit

/// A tool picked in the palette, as the board's own tools have it: a pen with a brush of the core's ink, an eraser, or the lasso.
enum BoardTool: Equatable {
    /// Colour in sRGB with its opacity; thinning is how much a lighter press narrows the line.
    struct Pen: Equatable {
        var size: Float
        var thinning: Float
        var red: Float
        var green: Float
        var blue: Float
        var opacity: Float
    }

    case pen(Pen)
    case entityEraser
    case strokeEraser(radius: Float)
    case lasso

    /// A marker's ink lets what is under it show through, as PencilKit draws it.
    static let markerOpacity: Float = 0.5
    static let penThinning: Float = 0.5

    /// None for the picker's tools the board has nothing for.
    init?(_ tool: PKTool) {
        switch tool {
        case let ink as PKInkingTool:
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, opacity: CGFloat = 1
            ink.color.getRed(&red, green: &green, blue: &blue, alpha: &opacity)
            let even = ink.inkType == .marker || ink.inkType == .monoline
            self = .pen(Pen(size: Float(ink.width), thinning: even ? 0 : BoardTool.penThinning, red: Float(red), green: Float(green), blue: Float(blue),
                            opacity: Float(opacity) * (ink.inkType == .marker ? BoardTool.markerOpacity : 1)))
        case let eraser as PKEraserTool:
            self = eraser.eraserType == .vector ? .entityEraser : .strokeEraser(radius: Float(eraser.width / 2))
        case is PKLassoTool:
            self = .lasso
        default:
            return nil
        }
    }

    func use(on board: dvb.Board) {
        switch self {
        case .pen(let pen): board.usePen(pen.size, pen.thinning, pen.red, pen.green, pen.blue, pen.opacity)
        case .entityEraser: board.useEntityEraser()
        case .strokeEraser(let radius): board.useStrokeEraser(radius)
        case .lasso: board.useLasso()
        }
    }
}
