import Foundation

/// Las filas de una `Table` o de una `List` que se ven con el estado: `filter={"$":"k","key":"col"}` (sólo Table)
/// deja las filas cuya columna vale lo que guarda `k` (o la etiqueta de esa opción en el Select de `name` k), y
/// `search={"$":"k"}` las que contienen el texto de `k` en alguna columna (en una List, en el title o el subtitle).
///
/// Sin nada elegido o sin texto se ven todas. Se compara en NFC, sin mayúsculas y sin espacios en los bordes. Es la
/// misma semántica que `filas_visibles` en `alfalfa/pacai/ui.py`, y las tres implementaciones pasan
/// `tests/conformidad/pacai-ui-filtro.json`.
public extension ScreenNode {

    // MARK: - Propiedades

    /// Lo que enseña una Table o una List que tiene filas cuando el filtro o el buscador no deja ver ninguna.
    static let noResults = "Sin resultados"

    // MARK: - Métodos públicos

    /// Los índices de las filas (`rows` en una Table, `items` en una List) que se ven. `nodes`: los de la pantalla,
    /// para leer las etiquetas de las opciones del Select del filtro.
    func visibleRows(in state: [String: ScreenValue], nodes: [String: ScreenNode]) -> [Int] {
        let table = component == "Table"
        guard let rows = prop(table ? "rows" : "items", in: state)?.array else { return [] }
        let keys = table ? (prop("columns", in: state)?.array ?? []).compactMap { $0.object?["key"]?.string }
            : ["title", "subtitle"]
        var chosen: Set<String>?
        var filterKey: String?
        if table, let filter = props["filter"]?.object, let name = filter["$"]?.string, let key = filter["key"]?.string {
            let current = state[name] ?? .null
            let values = (current.array ?? [current]).map(Self.plain).filter { !$0.isEmpty }
            if !values.isEmpty {
                var set = Set(values)
                for other in nodes.values where other.component == "Select" && other.props["name"]?.string == name {
                    for option in other.prop("options", in: state)?.array ?? [] {
                        guard let option = option.object, set.contains(Self.plain(option["value"] ?? .null)) else {
                            continue
                        }
                        let label = Self.plain(option["label"] ?? .null)
                        if !label.isEmpty { set.insert(label) }
                    }
                }
                chosen = set
                filterKey = key
            }
        }
        let search = props["search"]?.object?["$"]?.string.map { Self.plain(state[$0] ?? .null) } ?? ""
        return rows.indices.filter { index in
            guard let row = rows[index].object else { return false }
            if let chosen, let filterKey, !chosen.contains(Self.plain(row[filterKey] ?? .null)) { return false }
            if !search.isEmpty, !keys.contains(where: { Self.plain(row[$0] ?? .null).contains(search) }) {
                return false
            }
            return true
        }
    }

    /// `si={"$":"k","es":"v"}`: el nodo (y lo que lleva dentro) sólo se ve mientras el estado guarda `v` en `k`. Se
    /// compara en NFC, como `piezas.visible` en el motor y `esVisible` en la web. Sin `si`, se ve siempre.
    func isVisible(in state: [String: ScreenValue]) -> Bool {
        guard let si = props["si"]?.object, let key = si["$"]?.string, let value = si["es"]?.string else { return true }
        guard case let .string(current)? = state[key] else { return false }
        return current.precomposedStringWithCanonicalMapping == value.precomposedStringWithCanonicalMapping
    }

    // MARK: - Métodos privados

    /// El valor como texto que se compara: los enteros sin «.0», `true`/`false` y nada para listas u objetos.
    private static func plain(_ value: ScreenValue) -> String {
        let text: String
        switch value {
        case let .bool(flag): text = flag ? "true" : "false"
        case .number, .string: text = value.text
        case .null, .array, .object: return ""
        }
        return text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
