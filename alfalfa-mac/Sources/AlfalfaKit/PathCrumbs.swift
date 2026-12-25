import Foundation

/// Cómo está un paso: es el color de su punto.
public enum PathStepState: Equatable, Sendable {
    case done, current, halfDone, pending

    /// Lo que dice el color, para VoiceOver.
    public var spoken: String {
        switch self {
        case .done: return "hecho"
        case .current: return "en curso"
        case .halfDone: return "a medias"
        case .pending: return "por hacer"
        }
    }
}

/// Lo que enseña la miga de pan. El recorrido cambia con cada cosa que hace el agente; esto, sólo cuando hay algo que
/// volver a pintar.
public struct PathCrumbs: Equatable, Sendable {

    // MARK: - Tipos

    public struct Crumb: Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let shortTitle: String
        public let state: PathStepState
    }

    // MARK: - Propiedades

    public let crumbs: [Crumb]
    /// Lo que le queda por empezar.
    public let pending: [String]
    /// A qué volvió en el último paso, donde está ahora.
    public let returned: String?

    // MARK: - Inicializadores

    /// `isWorking`: hay un turno en marcha. Sin él, el paso en curso se quedó a medias.
    public init(_ path: SessionPath, isWorking: Bool) {
        crumbs = path.steps.map {
            Crumb(id: $0.id, title: $0.title, shortTitle: $0.shortTitle, state: path.state(of: $0, isWorking: isWorking))
        }
        pending = path.pending
        returned = (path.current ?? path.steps.last?.id).flatMap { path.returns(from: $0).last?.label }
    }
}

extension SessionPath {
    public func state(of step: PathStep, isWorking: Bool) -> PathStepState {
        if step.isDone { return .done }
        return step.id == current && isWorking ? .current : .halfDone
    }

    /// Dónde se ve en la conversación lo que pasó en un paso. Uno que se dio por hecho junto con otro no tiene sitio
    /// propio: el del que lo siguió.
    public func item(of step: Int) -> Int? {
        guard steps.indices.contains(step) else { return nil }
        return steps[step].visits.last?.item ?? steps[step...].lazy.compactMap { $0.visits.first?.item }.first
            ?? steps[..<step].last { !$0.visits.isEmpty }?.visits.last?.item
    }

    /// El paso con el que se hizo uno que se dio por hecho sin haber estado en curso.
    public func companion(of step: PathStep) -> PathStep? {
        step.visits.isEmpty ? steps[..<step.id].last { !$0.visits.isEmpty } : nil
    }
}

extension PathStep {
    /// Lo que se lee en su tarjeta: a qué llegó o lo último que contó, seguido y sin marcas de Markdown.
    public var gist: String? {
        says.map { TextPreview.line(PathTitle.clean(String($0.prefix(600))), limit: 320) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// «49 s», «22 min», «1 h 5 min»: en la tarjeta no hacen falta los segundos de un paso largo.
    public static func roughly(_ seconds: Double) -> String {
        if seconds < 59.5 { return "\(max(1, Int(seconds.rounded()))) s" }
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h" + (minutes % 60 > 0 ? " \(minutes % 60) min" : "")
    }
}
