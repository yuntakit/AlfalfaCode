import Foundation

/// Lo que se cortaría si la app se cerrara ahora: los encargos con un turno, una cola o una revisión en marcha y las
/// órdenes que un agente dejó abiertas (un servidor, un juego).
public struct UnfinishedWork: Equatable, Sendable {

    // MARK: - Constantes

    /// Títulos que se nombran; los demás se cuentan.
    static let named = 3

    // MARK: - Propiedades

    public let tasks: [String]
    public let processes: Int

    public var isEmpty: Bool { tasks.isEmpty && processes == 0 }

    /// El título de la pregunta al salir.
    public var question: String {
        switch (tasks.count, processes) {
        case (0, 1): return "¿Salir y cerrar el proceso que sigue abierto?"
        case (0, _): return "¿Salir y cerrar \(processes) procesos abiertos?"
        case (1, _): return "¿Salir y detener el encargo en marcha?"
        default: return "¿Salir y detener \(tasks.count) encargos en marcha?"
        }
    }

    public var explanation: String {
        guard !tasks.isEmpty else {
            return "Lo dejó abierto un agente (un servidor, una app…) y se cierra con AlfalfaCode."
        }
        let rest = tasks.count - Self.named
        var names = tasks.prefix(Self.named).map { "«\(TextPreview.line($0, limit: 60))»" }
        if rest > 0 { names.append("\(rest) más") }
        let list = names.count > 1 ? names.dropLast().joined(separator: ", ") + " y " + (names.last ?? "")
            : names.first ?? ""
        let half = tasks.count == 1 ? " se queda a medias. Podrás reanudarlo al volver."
            : " se quedan a medias. Podrás reanudarlos al volver."
        let open = processes == 0 ? "" : processes == 1 ? " También se cierra un proceso en segundo plano."
            : " También se cierran \(processes) procesos en segundo plano."
        return list + half + open
    }

    // MARK: - Inicializadores

    public init(tasks: [String], processes: Int = 0) {
        self.tasks = tasks
        self.processes = processes
    }
}
