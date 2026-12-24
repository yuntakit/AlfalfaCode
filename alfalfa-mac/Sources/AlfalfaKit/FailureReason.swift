import Foundation

/// Lo que se puede hacer ante el motivo de un turno que falló.
public enum FailureReason {

    /// Lo que se manda al reintentar. El motor guarda el mensaje y lo hecho hasta el fallo: basta con pedir que siga.
    public static let retryMessage = "Sigue con mi último mensaje: el turno anterior falló antes de terminar."

    /// La clave o la cuenta del modelo: falta, se rechazó o hay que iniciar sesión (`_ACCIONES` y `falta()` del motor).
    public static func isAboutAccess(_ text: String) -> Bool {
        ["falta de acceso", "Falta la clave", "en Proveedores"].contains { text.contains($0) }
    }
}
