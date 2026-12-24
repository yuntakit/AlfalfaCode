import Foundation

/// Cómo se escribe el estado de una sesión en su etiqueta de la barra lateral.
public enum SessionTag {
    /// Sin la explicación que lleva detrás («Interrumpida · se puede reanudar») y con mayúscula, como un nombre.
    public static func text(_ status: String) -> String {
        let name = status.components(separatedBy: " · ").first ?? status
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
