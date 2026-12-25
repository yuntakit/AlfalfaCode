import Foundation

/// Algo con lo que la persona puede trabajar sin buscar una clave (`opciones` de `alfalfa --primera-vez --json`).
public struct StartOption: Equatable, Identifiable, Sendable {

    /// Lo que falta para usarla.
    public enum State: String, Sendable {
        case ready = "listo"
        /// Ollama está instalado, pero cerrado.
        case closed = "cerrado"
        /// Falta iniciar sesión en su propio programa: Claude Code u Ollama.
        case signedOut = "sin_sesion"
        /// Se conecta en el navegador con la cuenta de la persona: el plan de ChatGPT.
        case connects = "conectar"
    }

    // MARK: - Propiedades

    public let id: String
    public let name: String
    public let state: State
    /// Con el que se empieza; nil hasta dar el paso que falta.
    public let model: String?

    // MARK: - Inicializadores

    public init(id: String, name: String, state: State, model: String? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.model = model
    }

    /// Una fila del motor. Un estado que esta app no conoce no se ofrece: no sabría qué hacer con él.
    init?(_ row: [String: Any]) {
        guard let id = row["id"] as? String, let state = (row["estado"] as? String).flatMap(State.init) else {
            return nil
        }
        let model = row["modelo"] as? String
        guard state != .ready || model != nil else { return nil }
        self.init(id: id, name: row["nombre"] as? String ?? id, state: state, model: model)
    }

    // MARK: - Métodos públicos

    /// El orden en que se enseñan. Quien ya trabajaba con Ollama lo tiene delante: lo normal es que sólo esté cerrado.
    public static func ordered(_ options: [StartOption], returning: Bool) -> [StartOption] {
        guard returning else { return options }
        return options.filter { $0.state == .closed } + options.filter { $0.state != .closed }
    }
}

/// Con qué modelo empieza un encargo nuevo.
public enum StartingModel {

    /// Quien no ha elegido modelo en la app empieza con el del motor si el de siempre no se puede usar: una clave
    /// guardada en la terminal o en Ajustes vale también aquí.
    public static func settled(current: String, chosen: Bool, offered: String?, in index: ModelIndex) -> String {
        guard !chosen, let offered, !index.isReady(current) else { return current }
        return offered
    }

    /// Falta elegir: el motor dice que el suyo no se puede usar y el de la app tampoco está listo.
    public static func isMissing(_ current: String, firstRun: FirstRun?, in index: ModelIndex) -> Bool {
        firstRun?.needed == true && !index.isReady(current)
    }
}
