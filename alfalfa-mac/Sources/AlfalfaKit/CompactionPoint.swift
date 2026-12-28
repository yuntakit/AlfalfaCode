import Foundation

/// Cuándo compacta sola una sesión: antes de que el modelo cobre más por contexto largo (Ahorro) o al llegar a un
/// porcentaje de su ventana.
public enum CompactionPoint: Hashable, Sendable {
    case saving
    case percent(Int)

    // MARK: - Constantes

    /// Los que admite el motor. El 90 % es el «contexto completo» de siempre.
    public static let percents = 20...90
    /// Los del menú; cualquier otro se escribe.
    public static let suggested = [50, 60, 70, 80, 90]

    // MARK: - Inicializadores

    /// «ahorro», «completo», «60» o «60 %», como `--context` y lo que se guarda en Ajustes.
    public init?(argument: String) {
        let text = argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch text {
        case "ahorro", "saving": self = .saving
        case "completo", "contexto completo", "full": self = .percent(Self.percents.upperBound)
        default:
            let number = text.hasSuffix("%") ? String(text.dropLast()).trimmingCharacters(in: .whitespaces) : text
            guard let percent = Int(number), Self.percents.contains(percent) else { return nil }
            self = .percent(percent)
        }
    }

    // MARK: - Propiedades

    public var argument: String {
        switch self {
        case .saving: return "ahorro"
        case let .percent(percent): return "\(percent)%"
        }
    }

    public var label: String {
        switch self {
        case .saving: return "Ahorro"
        case let .percent(percent): return "Al \(percent) %"
        }
    }

    public var explanation: String {
        switch self {
        case .saving: return "Compacta antes de que el modelo cobre más por contexto largo."
        case let .percent(percent): return "Compacta al llegar al \(percent) % de la ventana del modelo."
        }
    }

    var mode: ContextMode { self == .saving ? .saving : .full }

    var percent: Int? {
        guard case let .percent(value) = self else { return nil }
        return value
    }

    /// La orden que lo pone en una sesión abierta.
    public var command: AlfalfaCommand {
        .contextMode(mode, percent: percent == Self.percents.upperBound ? nil : percent)
    }

    /// El número con el que empieza «Otro porcentaje…».
    public var percentShown: Int { percent ?? 60 }

    // MARK: - Métodos públicos

    /// Los porcentajes del menú y, en su sitio, el que ya hay si es otro.
    public static func options(including point: CompactionPoint) -> [CompactionPoint] {
        Set(suggested + [point.percent].compactMap { $0 }).sorted().map(CompactionPoint.percent)
    }

    /// A cuántos tokens compacta con una ventana de `limit`, como lo calcula el motor.
    public func tokens(limit: Int, tier: PriceTier?) -> Int {
        let whole = limit * (percent ?? Self.percents.upperBound) / 100
        guard self == .saving, let tier else { return whole }
        return min(whole, tier.from * Self.percents.upperBound / 100)
    }
}
