import Foundation

/// Junta lo que va llegando del motor y lo entrega al hilo principal por tandas.
///
/// Mientras el modelo escribe, el motor manda un mensaje por trozo, decenas por segundo, y cada uno
/// repintaba la ventana. Tras un rato en silencio el primero sale al momento; los que llegan seguidos
/// esperan a la tanda siguiente, siempre en orden.
public final class MessageBatches<Message: Sendable>: @unchecked Sendable {

    // MARK: - Propiedades

    private let interval: Double
    private let deliver: @MainActor ([Message]) -> Void
    private let lock = NSLock()
    private var waiting: [Message] = []
    private var scheduled = false
    /// Cuándo salió la última tanda (segundos del reloj del sistema, que no retrocede).
    private var last = -Double.infinity

    // MARK: - Inicializadores

    /// `interval`: segundos entre una tanda y la siguiente, como poco.
    public init(every interval: Double, deliver: @escaping @MainActor ([Message]) -> Void) {
        self.interval = interval
        self.deliver = deliver
    }

    // MARK: - Métodos públicos

    /// Desde cualquier cola.
    public func add(_ message: Message) {
        lock.lock()
        waiting.append(message)
        let first = !scheduled
        scheduled = true
        let delay = max(0, last + interval - Self.now)
        lock.unlock()
        guard first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in MainActor.assumeIsolated { flush() } }
    }

    /// Entrega ya lo que espere: antes de atender el final del proceso, para no adelantarlo a sus mensajes.
    @MainActor public func flush() {
        lock.lock()
        let batch = waiting
        waiting = []
        scheduled = false
        last = Self.now
        lock.unlock()
        if !batch.isEmpty { deliver(batch) }
    }

    // MARK: - Métodos privados

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
}

extension AlfalfaMessage {
    /// Los trozos seguidos de una misma respuesta, en uno: cada uno trae todo el texto hasta ahí, así que
    /// vale el del último, con las pantallas de todos. Lo demás queda igual y en su orden.
    public static func joiningPartials(_ messages: [AlfalfaMessage]) -> [AlfalfaMessage] {
        var result: [AlfalfaMessage] = []
        for message in messages {
            if case let .partialMessage(next) = message, case let .partialMessage(previous)? = result.last,
               previous.id == next.id {
                result[result.count - 1] = .partialMessage(PartialMessage(id: next.id, text: next.text,
                                                                          screens: previous.screens + next.screens))
            } else {
                result.append(message)
            }
        }
        return result
    }
}
