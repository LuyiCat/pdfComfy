import Foundation

enum EditorMode: String, Equatable {
    case browse
    case pen
    case highlighter
    case eraser
    case text
}

struct DrawingSettings: Equatable {
    var color: AnnotationColor = .blue
    var penWidth: Double = 3
    var highlighterWidth: Double = 18
    var eraserWidth: Double = 24
    var textFontSize: Double = 16

    var width: Double {
        get {
            switch tool {
            case .highlighter: highlighterWidth
            case .eraser: eraserWidth
            default: penWidth
            }
        }
        set {
            switch tool {
            case .highlighter: highlighterWidth = newValue
            case .eraser: eraserWidth = newValue
            default: penWidth = newValue
            }
        }
    }

    var tool: EditorMode = .pen
}
