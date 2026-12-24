import Foundation

/// El aviso de macOS de que algo acabó mientras mirabas otra cosa. Sólo lleva el título de la sesión: ni la orden ni
/// lo que contestó el agente.
public struct FinishNotice: Equatable, Sendable {

    // MARK: - Propiedades

    public let title: String
    public let body: String

    // MARK: - Inicializadores

    /// Un turno que terminó. nil si lo paró la persona: ya lo sabe.
    public init?(outcome: Outcome, task: String) {
        if outcome.exitCode == 130 || ["cortado", "interrupted"].contains(outcome.state) { return nil }
        if outcome.state == "blocked" {
            title = "Un encargo necesita que lo mires"
        } else if outcome.exitCode == 0 || outcome.state == "completed" {
            title = "Encargo terminado"
        } else {
            title = "Un encargo no ha podido terminar"
        }
        body = Self.line(task)
    }

    /// Un turno de Antigravity, que no es una sesión de AlfalfaCode. nil si lo paró la persona.
    public init?(antigravity outcome: Outcome, task: String) {
        guard outcome.exitCode != 130 else { return nil }
        title = outcome.exitCode == 0 ? "Antigravity ha terminado" : "Antigravity no ha podido terminar"
        body = Self.line(task)
    }

    /// Una cola que dejó de trabajar. nil si la paró la persona.
    public init?(queue: TaskQueue, task: String) {
        guard queue.state == "completada" else { return nil }
        let failed = queue.jobs.filter { ["failed", "blocked"].contains($0.state) }.count
        title = failed == 0 ? "Cola de encargos terminada"
            : "Cola terminada: \(failed) de \(queue.jobs.count) encargos \(failed == 1 ? "falló" : "fallaron")"
        body = Self.line(task)
    }

    /// La ventana se cerró con agentes trabajando: la app sigue, y conviene saberlo.
    public init?(windowClosedWith work: UnfinishedWork) {
        guard !work.isEmpty else { return nil }
        title = "AlfalfaCode sigue trabajando"
        let running = work.tasks + [work.antigravity].compactMap { $0 }
        body = running.count == 1 ? "«\(TextPreview.line(running[0], limit: 80))» sigue en marcha."
            : running.isEmpty ? "Hay procesos abiertos en segundo plano."
            : "\(running.count) encargos siguen en marcha."
    }

    // MARK: - Métodos privados

    private static func line(_ text: String) -> String { TextPreview.line(text, limit: 120) }
}
