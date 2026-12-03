import Foundation

/// De qué son los tokens de la sesión (`tokens_desglose` y `equivalente_api` de `uso_sesion`).
/// Un dato que el proveedor no mide es nil, no cero.
public struct TokenUsage: Equatable, Sendable {
    public var fresh: Int?
    public var cacheRead: Int?
    public var cacheWritten: Int?
    public var output: Int?
    /// Lo que no se pudo repartir (respuestas sin métricas).
    public var unclassified: Int
    /// Cuánto del total gastaron los subagentes.
    public var subagents: Int
    /// Falta saber parte de la caché escrita: el equivalente en API es un mínimo.
    public var cacheWriteIncomplete: Bool
    /// Lo que habría costado por API un modelo de plan, en USD. Orientativo: no es gasto.
    public var apiEquivalent: Double?
    public var apiEquivalentPartial: Bool

    /// nil si el evento no trae desglose ni equivalente.
    public init?(breakdown: Any?, equivalent: Any?) {
        let parts = breakdown as? [String: Any]
        let api = equivalent as? [String: Any]
        guard parts != nil || api != nil else { return nil }
        func tokens(_ key: String) -> Int? { (parts?[key] as? NSNumber).map { max(0, $0.intValue) } }
        fresh = tokens("entrada_nueva")
        cacheRead = tokens("cache_leidos")
        cacheWritten = tokens("cache_escritos")
        output = tokens("salida")
        unclassified = tokens("sin_desglose") ?? 0
        subagents = tokens("subagentes") ?? 0
        let missing = parts?["sin_medir"] as? [String] ?? []
        cacheWriteIncomplete = missing.contains("cache_escritos") || missing.contains("cache_written")
        let usd = (api?["usd"] as? NSNumber)?.doubleValue
        apiEquivalent = usd.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        apiEquivalentPartial = api?["es_minimo"] as? Bool ?? false
    }

    /// «1.200 nuevos · 8.000 de caché · caché escrita sin dato · 300 de salida»; nil si no hay nada que repartir.
    public var text: String? {
        guard fresh != nil || cacheRead != nil || output != nil else { return nil }
        var parts: [String] = []
        if let fresh { parts.append(BudgetFormat.tokens(fresh) + " nuevos") }
        if let cacheRead { parts.append(BudgetFormat.tokens(cacheRead) + " leídos de caché") }
        if let cacheWritten {
            parts.append(BudgetFormat.tokens(cacheWritten) + " escritos en caché"
                         + (cacheWriteIncomplete ? " (dato incompleto)" : ""))
        } else {
            parts.append("caché escrita sin dato")
        }
        if let output { parts.append(BudgetFormat.tokens(output) + " de salida") }
        if unclassified > 0 { parts.append(BudgetFormat.tokens(unclassified) + " sin desglosar") }
        if subagents > 0 { parts.append("de ellos, " + BudgetFormat.tokens(subagents) + " de subagentes") }
        return parts.joined(separator: " · ")
    }

    /// «unos 12,40 $» o «al menos 12,40 $».
    public var equivalentText: String? {
        apiEquivalent.map { (apiEquivalentPartial ? "al menos " : "unos ") + CatalogFormat.cost($0) }
    }
}
