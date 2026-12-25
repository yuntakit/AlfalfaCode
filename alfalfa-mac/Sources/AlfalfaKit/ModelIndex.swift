import Foundation

/// La lista de modelos, con cada nombre a mano. Con cientos de modelos, buscar uno por uno recorriendo la
/// lista en cada repintado del selector costaba más que pintarlo.
public struct ModelIndex: Sendable {

    // MARK: - Propiedades

    public let models: [ModelInfo]
    private let positions: [String: Int]

    // MARK: - Inicializadores

    public init(_ models: [ModelInfo] = []) {
        self.models = models
        positions = Dictionary(models.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Métodos públicos

    /// Como `ModelProvider.listed`: el nombre con que la lista trae un modelo guardado.
    public func listed(_ name: String) -> String {
        if positions[name] != nil { return name }
        let explicit = "ollama/" + name
        return positions[explicit] != nil ? explicit : name
    }

    /// La fila de la lista de un modelo, si está.
    public func info(for name: String) -> ModelInfo? {
        positions[listed(name)].map { models[$0] }
    }

    /// Se puede usar ya: está en la lista y a su proveedor no le falta la clave.
    public func isReady(_ name: String) -> Bool { info(for: name).map { $0.missingKey == nil } ?? false }

    /// Como `ModelProvider.id(of:in:)`: el proveedor de la lista o, si el modelo no está, el del prefijo.
    public func provider(of name: String) -> String {
        info(for: name)?.provider ?? ModelProvider.id(of: listed(name))
    }
}
