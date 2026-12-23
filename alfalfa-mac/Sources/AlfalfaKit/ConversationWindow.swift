import Foundation

/// Qué tramo de una conversación larga se pinta.
///
/// Todas las filas de la conversación existen a la vez (no es una lista perezosa), así que abrir una de
/// cientos de mensajes dejaba la app varios segundos sin responder. Se abre por el final, con las
/// anteriores a un clic. El tramo sólo cambia al abrir la conversación o al pedir más: lo que llega se
/// añade debajo y nada se mueve mientras se lee.
public struct ConversationWindow: Equatable, Sendable {

    // MARK: - Constantes

    /// Las filas con las que se abre y las que añade cada «Ver los anteriores».
    public static let page = 40
    /// Con menos que esconder no merece la pena el botón.
    static let margin = 10

    // MARK: - Propiedades

    /// El elemento por el que empieza lo que se pinta; nil, desde el principio.
    public private(set) var first: Int?

    // MARK: - Inicializadores

    public init() {}

    // MARK: - Métodos públicos

    /// Al abrir la conversación, o volver a ella: el tramo final.
    public mutating func open(_ items: [TimelineItem]) {
        first = nil
        move(to: items.count - Self.page, in: items)
    }

    /// Cuántas filas quedan sin pintar, antes de la primera.
    public func hidden(in items: [TimelineItem]) -> Int {
        guard let first else { return 0 }
        return items.firstIndex { $0.id == first } ?? 0
    }

    public mutating func showEarlier(in items: [TimelineItem]) {
        move(to: hidden(in: items) - Self.page, in: items)
    }

    /// Enseña hasta el elemento `id`: el resultado de una búsqueda.
    public mutating func reveal(_ id: Int, in items: [TimelineItem]) {
        guard let index = items.firstIndex(where: { $0.id == id }), index < hidden(in: items) else { return }
        move(to: index, in: items)
    }

    // MARK: - Métodos privados

    /// Empieza en `index` o, si está cerca, en el mensaje de la persona con el que empezó ese turno.
    private mutating func move(to index: Int, in items: [TimelineItem]) {
        guard index >= Self.margin, index < items.count else { first = nil; return }
        let near = items[(index - Self.margin)...index]
        let turn = near.lastIndex { if case .user = $0 { return true } else { return false } }
        first = items[turn ?? index].id
    }
}
