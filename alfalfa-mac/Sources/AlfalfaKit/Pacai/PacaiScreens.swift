import Foundation

/// El perfil `ui` de PACAI en el cliente de la app: lo que declara en su `hello`.
extension PacaiClient {
    /// Lo que la app sabe dibujar (`render.ui`): el catálogo base entero, `Metric` y las tres acciones.
    static let screenCatalog: [String: Any] = [
        "version": "1", "catalog": "base", "actions": ["send", "set", "open_url"],
        "limits": ["max_nodes": 300, "max_depth": Screen.maxDepth],
        "components": ["Metric": metric]
    ]

    /// Una cifra cualquiera ya escrita, el componente propio que dibuja `ScreenNodeView`. Copia de
    /// `docs/pacai/ejemplos/componente-metric.json` (una prueba comprueba que no se separen).
    static let metric: [String: Any] = [
        "description": "Una cifra cualquiera ya escrita (dinero, porcentajes, conteos, fechas): value es el texto que "
            + "se ve; detail, una nota corta.",
        "positional": "label",
        "props": [
            "type": "object",
            "properties": ["label": ["type": "string"], "value": ["type": "string"], "detail": ["type": "string"]],
            "required": ["label", "value"],
            "additionalProperties": false
        ],
        "example": [[
            "id": "abiertos", "component": "Metric",
            "props": ["label": "Tickets abiertos", "value": "128", "detail": "12 más que ayer"]
        ]]
    ]
}
