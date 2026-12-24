import Foundation

/// Qué hace el botón redondo del cuadro de una sesión, y si «Detener» necesita su propio botón al lado.
///
/// Con algo escrito siempre envía: con el agente trabajando, el mensaje se encola y lo lee en su siguiente paso, sin
/// cortar lo que hace. Con el cuadro vacío no hay nada que enviar: entonces lo detiene.
public struct ComposerAction: Equatable, Sendable {

    // MARK: - Propiedades

    public enum Main: Equatable, Sendable { case send, stop }

    public let main: Main
    /// Hay algo que enviar.
    public let hasDraft: Bool
    /// Detener sigue a mano mientras escribes, aparte del botón redondo.
    public let offersStop: Bool

    // MARK: - Inicializadores

    public init(text: String, attachments: Int, running: Bool) {
        hasDraft = attachments > 0 || text.contains { !$0.isWhitespace }
        main = running && !hasDraft ? .stop : .send
        offersStop = running && hasDraft
    }
}
