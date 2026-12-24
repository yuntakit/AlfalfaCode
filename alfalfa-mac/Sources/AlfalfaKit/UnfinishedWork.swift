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
    /// Lo que está haciendo Antigravity. Va aparte porque su sesión se cierra con la app y no se puede reanudar.
    public let antigravity: String?

    public var isEmpty: Bool { !stopsAgents && processes == 0 }
    /// Hay algún agente a medias, y no sólo procesos abiertos.
    public var stopsAgents: Bool { !tasks.isEmpty || antigravity != nil }

    /// El título de la pregunta al salir.
    public var question: String {
        if tasks.isEmpty, antigravity != nil { return "¿Salir y detener a Antigravity?" }
        let running = tasks.count + (antigravity == nil ? 0 : 1)
        switch (running, processes) {
        case (0, 1): return "¿Salir y cerrar el proceso que sigue abierto?"
        case (0, _): return "¿Salir y cerrar \(processes) procesos abiertos?"
        case (1, _): return "¿Salir y detener el encargo en marcha?"
        default: return "¿Salir y detener \(running) encargos en marcha?"
        }
    }

    public var explanation: String {
        let open = processes == 0 ? "" : processes == 1 ? " También se cierra un proceso en segundo plano."
            : " También se cierran \(processes) procesos en segundo plano."
        guard !tasks.isEmpty else {
            guard let antigravity else {
                return "Lo dejó abierto un agente (un servidor, una app…) y se cierra con AlfalfaCode."
            }
            return "«\(TextPreview.line(antigravity, limit: 60))» se queda a medias y su sesión se cierra: al volver "
                + "tendrás que empezar otra." + open
        }
        let rest = tasks.count - Self.named
        var names = tasks.prefix(Self.named).map { "«\(TextPreview.line($0, limit: 60))»" }
        if rest > 0 { names.append("\(rest) más") }
        let list = names.count > 1 ? names.dropLast().joined(separator: ", ") + " y " + (names.last ?? "")
            : names.first ?? ""
        let half = tasks.count == 1 ? " se queda a medias. Podrás reanudarlo al volver."
            : " se quedan a medias. Podrás reanudarlos al volver."
        let other = antigravity == nil ? "" : " Antigravity también se detiene, y su sesión no se puede reanudar."
        return list + half + other + open
    }

    // MARK: - Inicializadores

    public init(tasks: [String], processes: Int = 0, antigravity: String? = nil) {
        self.tasks = tasks
        self.processes = processes
        self.antigravity = antigravity
    }
}
