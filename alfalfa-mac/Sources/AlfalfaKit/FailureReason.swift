import Foundation

/// Lo que se puede hacer ante el motivo de un turno que falló.
public enum FailureReason {

    /// Lo que arregla el fallo, si se sabe.
    public enum Fix: Equatable, Sendable {
        case openOllama
        case signInToOllama
        case signInToClaudeCode
        /// Cambiar la clave o la cuenta en Ajustes ▸ Proveedores.
        case openProviders
    }

    // MARK: - Constantes

    /// Lo que se manda al reintentar. El motor guarda el mensaje y lo hecho hasta el fallo: basta con pedir que siga.
    public static let retryMessage = "Sigue con mi último mensaje: el turno anterior falló antes de terminar."

    // MARK: - Métodos públicos

    /// Por las palabras del motor: `_ACCIONES` de `reintentos/fallos.py`, `falta()` y `accion()` de cada proveedor.
    public static func fix(for text: String) -> Fix? {
        if text.contains("Claude Code no tiene una sesión iniciada") { return .signInToClaudeCode }
        if text.contains("inicia sesión en Ollama") { return .signInToOllama }
        if text.contains("servicio de Ollama") { return .openOllama }
        return isAboutAccess(text) ? .openProviders : nil
    }

    /// Repetirlo tal cual daría el mismo fallo: el modelo no existe, la clave no vale, la cuota se acabó…
    public static func isDefinitive(_ text: String) -> Bool {
        if let fix = fix(for: text), fix != .openOllama { return true }
        return ["no se reintenta.", "no se reintenta y", "No se encontró Claude Code", "no tiene cuota disponible"]
            .contains { text.contains($0) }
    }

    /// La clave o la cuenta del modelo: falta, se rechazó o hay que iniciar sesión.
    public static func isAboutAccess(_ text: String) -> Bool {
        ["falta de acceso", "Falta la clave", "en Proveedores", "▸ Proveedores"].contains { text.contains($0) }
    }
}
