import CoreGraphics

/// Lo que enseña la miga de pan en el hueco que tiene, sin salirse nunca de él. Al estrecharse cede en este orden: los
/// pasos que no caben se juntan en «3 pasos más», que los enseña al pulsarlo; se quitan «volvió a…» y «quedan 2», que
/// también los dice el canvas; se corta el título y, cuando ya casi no se lee, «3 pasos más» se queda en «+3».
public struct PathStrip: Equatable, Sendable {

    // MARK: - Tipos

    public enum Part: Equatable, Sendable {
        case step(Int)
        case more([Int])
    }

    /// Lo que ocupa cada cosa sin cortarla.
    public struct Sizes: Equatable, Sendable {
        /// Cada paso, con su título.
        public var steps: [CGFloat]
        /// «3 pasos más», y «+3».
        public var more: CGFloat
        public var shortMore: CGFloat
        /// La flecha entre dos pasos.
        public var separator: CGFloat
        /// «volvió a…» y «quedan 2», con lo que las separa del último paso; 0 si no hay.
        public var returned: CGFloat
        public var left: CGFloat

        public init(steps: [CGFloat], more: CGFloat, shortMore: CGFloat, separator: CGFloat, returned: CGFloat = 0, left: CGFloat = 0) {
            (self.steps, self.more, self.shortMore) = (steps, more, shortMore)
            (self.separator, self.returned, self.left) = (separator, returned, left)
        }
    }

    // MARK: - Constantes

    /// Un título más corto que esto no dice nada.
    private static let readable: CGFloat = 130

    // MARK: - Propiedades

    public let parts: [Part]
    /// Lo que ocupa cada paso a la vista: menos que él si hay que cortar su título.
    public let widths: [Int: CGFloat]
    public let showsReturned: Bool
    public let showsLeft: Bool
    /// «3 pasos más» se queda en «+3».
    public let isShort: Bool

    // MARK: - Inicializadores

    /// Nunca falta el último paso, que es donde está el agente, ni `kept`, el que se está mirando, mientras quepa algo de
    /// su título; después, los de los extremos: de dónde viene y por dónde empezó.
    public init(_ sizes: Sizes, in width: CGFloat, keeping kept: Int? = nil) {
        let count = sizes.steps.count
        let least = Self.parts(Set([count - 1, kept].compactMap { $0 }.filter(sizes.steps.indices.contains)), of: count)
        let needed = min(Self.length(least, sizes), Self.length(Self.parts(Set(sizes.steps.indices), of: count), sizes))
        showsLeft = sizes.left > 0 && needed + sizes.left <= width
        showsReturned = sizes.returned > 0 && needed + sizes.left + sizes.returned <= width
        let room = width - (showsLeft ? sizes.left : 0) - (showsReturned ? sizes.returned : 0)
        var sizes = sizes
        func fitted(keeping kept: Int?) -> (parts: [Part], limit: CGFloat) {
            let parts = Self.fit(sizes, in: room, keeping: kept)
            return (parts, Self.limit(parts, sizes, in: room))
        }
        var best = fitted(keeping: kept)
        isShort = count > 1 && best.limit < Self.readable
        if isShort {
            sizes.more = sizes.shortMore
            best = fitted(keeping: kept)
        }
        if kept != nil, best.limit < Self.readable / 2 { best = fitted(keeping: nil) }
        parts = best.parts
        widths = Dictionary(uniqueKeysWithValues: Self.steps(parts).map { ($0, min(sizes.steps[$0], best.limit)) })
    }

    // MARK: - Métodos privados

    private static func fit(_ sizes: Sizes, in width: CGFloat, keeping kept: Int?) -> [Part] {
        guard let last = sizes.steps.indices.last else { return [] }
        let all = parts(Set(sizes.steps.indices), of: sizes.steps.count)
        if length(all, sizes) <= width { return all }
        let ends = sizes.steps.indices.flatMap { [last - 1 - $0, $0] }.filter { sizes.steps.indices.contains($0) }
        var shown: Set<Int> = [last]
        for index in [kept].compactMap({ $0 }) + ends where !shown.contains(index) && sizes.steps.indices.contains(index) {
            let wider = shown.union([index])
            if index == kept || length(parts(wider, of: sizes.steps.count), sizes) <= width { shown = wider }
        }
        return parts(shown, of: sizes.steps.count)
    }

    private static func parts(_ shown: Set<Int>, of count: Int) -> [Part] {
        (0..<count).reduce(into: []) { parts, index in
            if shown.contains(index) {
                parts.append(.step(index))
            } else if case let .more(hidden)? = parts.last {
                parts[parts.count - 1] = .more(hidden + [index])
            } else {
                parts.append(.more([index]))
            }
        }
    }

    private static func steps(_ parts: [Part]) -> [Int] {
        parts.compactMap { if case let .step(index) = $0 { return index } else { return nil } }
    }

    private static func length(_ parts: [Part], _ sizes: Sizes) -> CGFloat {
        parts.reduce(CGFloat(max(0, parts.count - 1)) * sizes.separator) { length, part in
            if case let .step(index) = part { return length + sizes.steps[index] }
            return length + sizes.more
        }
    }

    /// Lo más que puede ocupar un paso para que quepan todos. Los que no llegan a tanto se quedan como están.
    private static func limit(_ parts: [Part], _ sizes: Sizes, in width: CGFloat) -> CGFloat {
        let steps = steps(parts).map { sizes.steps[$0] }.sorted()
        var room = width - (length(parts, sizes) - steps.reduce(0, +))
        for (index, step) in steps.enumerated() {
            let share = room / CGFloat(steps.count - index)
            if step > share { return max(0, share.rounded(.down)) }
            room -= step
        }
        return .infinity
    }
}
