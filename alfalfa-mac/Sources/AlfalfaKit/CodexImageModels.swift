import Foundation

/// Los modelos de Codex que pueden preparar el pedido de una imagen, con los esfuerzos que admite cada uno. La lista la
/// da el Codex de la persona, por el motor.
public struct CodexImageModels: Equatable, Sendable {

    // MARK: - Tipos

    public struct Model: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let efforts: [String]

        public init(id: String, name: String, efforts: [String]) {
            self.id = id
            self.name = name
            self.efforts = efforts
        }
    }

    // MARK: - Propiedades

    public let models: [Model]
    /// Lo que usa Codex si no se elige nada, o nil si no lo dijo.
    public let defaultModel: String?
    public let defaultEffort: String?

    // MARK: - Inicializadores

    public init?(models: [Model], defaultModel: String? = nil, defaultEffort: String? = nil) {
        guard !models.isEmpty else { return nil }
        self.models = models
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
    }

    /// Del evento `proveedor_imagen`. Sin lista (un motor de antes, o Codex no contestó): nil.
    init?(object: [String: Any]) {
        let rows = object["modelos_codex_imagen"] as? [[String: Any]] ?? []
        let standard = object["codex_por_defecto"] as? [String: Any]
        self.init(models: rows.compactMap { row in
            guard let id = row["modelo"] as? String, !id.isEmpty else { return nil }
            return Model(id: id, name: row["nombre"] as? String ?? id, efforts: row["esfuerzos"] as? [String] ?? [])
        }, defaultModel: standard?["modelo"] as? String, defaultEffort: standard?["esfuerzo"] as? String)
    }

    // MARK: - Métodos públicos

    public func name(of id: String) -> String { models.first { $0.id == id }?.name ?? id }

    /// Los modelos del selector: los de Codex y, si ya no está entre ellos, el que se guardó.
    public func options(chosen: String) -> [Model] {
        chosen.isEmpty || models.contains { $0.id == chosen }
            ? models : models + [Model(id: chosen, name: chosen, efforts: [])]
    }

    /// Los esfuerzos que admite `model` (vacío: el predeterminado). Vacío si no se sabe.
    public func efforts(for model: String) -> [String] {
        let id = model.isEmpty ? defaultModel : model
        return models.first { $0.id == id }?.efforts ?? []
    }

    /// El esfuerzo que se queda al pasar a `model`: el elegido si lo admite; si no, el predeterminado (vacío).
    public func effort(_ effort: String, movingTo model: String) -> String {
        efforts(for: model).contains(effort) ? effort : ""
    }
}
