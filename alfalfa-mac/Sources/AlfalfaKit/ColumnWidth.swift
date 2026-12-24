import Foundation

/// El ancho de una columna que se cambia arrastrando su borde, como en Claude Code, sin bajar de lo que necesitan sus
/// textos ni comerse la conversación.
public struct ColumnWidth: Equatable, Sendable {

    // MARK: - Constantes

    public static let sidebar = ColumnWidth(standard: 300, minimum: 200, maximum: 420, isTrailing: false)
    /// El panel de la derecha: ancho, para leer el código de «Cambios».
    public static let panel = ColumnWidth(standard: 320, minimum: 260, maximum: 760, isTrailing: true)

    // MARK: - Propiedades

    public let standard: Double
    public let minimum: Double
    public let maximum: Double
    /// Está a la derecha: su borde es el izquierdo, y arrastrarlo hacia la izquierda la ensancha.
    public let isTrailing: Bool

    // MARK: - Métodos públicos

    /// Dentro de los límites; lo que no es un número vuelve al ancho de siempre.
    public func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return standard }
        return min(maximum, max(minimum, value.rounded()))
    }

    /// El ancho mientras se arrastra: el de partida más lo arrastrado.
    public func dragged(from start: Double, by translation: Double) -> Double {
        clamp(isTrailing ? start - translation : start + translation)
    }
}
