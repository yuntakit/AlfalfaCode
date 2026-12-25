import Foundation

/// Los modelos con los que la API de OpenAI puede dibujar las imágenes. La lista la da el motor: OpenAI los retira cada
/// pocos meses, así que también vale uno que no esté en ella.
public struct OpenAIImageModels: Equatable, Sendable {

    // MARK: - Propiedades

    /// Los que conoce el motor, con el predeterminado el primero.
    public let known: [String]
    /// El que puso la persona, o nil si usa el predeterminado.
    public let chosen: String?

    public var standard: String { known[0] }
    public var current: String { chosen ?? standard }
    /// Los del selector: los conocidos y, si es otro, el que se escribió a mano.
    public var options: [String] { known.contains(current) ? known : known + [current] }

    // MARK: - Inicializadores

    public init?(known: [String], chosen: String? = nil) {
        guard !known.isEmpty else { return nil }
        self.known = known
        self.chosen = chosen
    }

    /// Del evento `proveedor_imagen`. Un motor de antes, que no deja elegirlo, no manda la lista: nil.
    init?(object: [String: Any]) {
        self.init(known: object["modelos_openai_imagen"] as? [String] ?? [],
                  chosen: object["modelo_openai_imagen"] as? String)
    }

    // MARK: - Métodos públicos

    /// Lo que se le pasa a `--modelo-imagen-openai`. Con el predeterminado va «-»: si una versión nueva lo cambia, se
    /// sigue el cambio.
    public func argument(for name: String) -> String { name == standard ? "-" : name }

    /// Si `name` puede ser un identificador de modelo: lo mismo que acepta el motor.
    public static func isValid(_ name: String) -> Bool {
        name.range(of: "\\A[A-Za-z0-9][A-Za-z0-9._-]{0,119}\\z", options: .regularExpression) != nil
    }
}
