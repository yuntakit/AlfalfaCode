import Foundation

/// Lo que una sesión que trabaja en otro proceso espera de ti (`te_espera` de `--sesiones`).
public struct SessionWait: Equatable, Sendable {
    /// Desde cuándo (segundos desde 1970), para qué se pide y cuántas respuestas faltan.
    public var since: Double
    public var purpose: String
    public var count: Int

    public init(since: Double, purpose: String, count: Int = 1) {
        self.since = since
        self.purpose = purpose
        self.count = count
    }

    init?(object value: Any?) {
        guard let object = value as? [String: Any], let since = (object["desde"] as? NSNumber)?.doubleValue,
              since.isFinite else { return nil }
        self.init(since: since, purpose: object["proposito"] as? String ?? "",
                  count: max(1, object["cuantas"] as? Int ?? 1))
    }

    /// «Te espera: compilar el proyecto (y 1 más)».
    public var text: String {
        let what = purpose.isEmpty ? "una respuesta" : purpose
        return "Te espera: " + what + (count > 1 ? " (y \(count - 1) más)" : "")
    }
}

/// Decide cuándo avisar de que una sesión te espera: una sola vez por espera y sólo si dura.
public struct WaitingNotices: Sendable {
    public static let delay: Double = 120
    private var since: [String: Double] = [:]
    private var told: Set<String> = []

    public init() {}

    /// `waiting`: las sesiones que esperan ahora y desde cuándo (nil: desde que esta app lo ve).
    /// Devuelve las que toca avisar en este momento.
    public mutating func due(_ waiting: [String: Double?], now: Double) -> [String] {
        for id in since.keys where waiting[id] == nil {
            since[id] = nil
            told.remove(id)
        }
        var due: [String] = []
        for (id, start) in waiting {
            // Otra espera de la misma sesión (empezó después) vuelve a contar.
            if let start, let before = since[id], start > before + 0.5 { told.remove(id); since[id] = start }
            let from = since[id] ?? start ?? now
            since[id] = from
            if now - from >= Self.delay, told.insert(id).inserted { due.append(id) }
        }
        return due.sorted()
    }
}
