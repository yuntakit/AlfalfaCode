import CoreGraphics

/// Qué pasos caben en la miga de pan. Los que no, se juntan en «3 pasos más», que los enseña al pulsarlo.
public enum PathStrip {
    public enum Part: Equatable, Sendable {
        case step(Int)
        case more([Int])
    }

    /// `widths`: lo que ocupa cada paso con su título. `more` y `separator`: lo que ocupan «3 pasos más» y la flecha.
    /// Nunca falta el último, que es donde está el agente, ni `kept`, el que se está mirando; después, los de los
    /// extremos: de dónde viene y por dónde empezó.
    public static func fit(_ widths: [CGFloat], more: CGFloat, separator: CGFloat, in width: CGFloat, keeping kept: Int? = nil) -> [Part] {
        guard let last = widths.indices.last else { return [] }
        let all = parts(Set(widths.indices), of: widths.count)
        if length(all, widths, more, separator) <= width { return all }
        let ends = widths.indices.flatMap { [last - 1 - $0, $0] }.filter { widths.indices.contains($0) }
        var shown: Set<Int> = [last]
        for index in [kept].compactMap({ $0 }) + ends where !shown.contains(index) && widths.indices.contains(index) {
            let wider = shown.union([index])
            if index == kept || length(parts(wider, of: widths.count), widths, more, separator) <= width { shown = wider }
        }
        return parts(shown, of: widths.count)
    }

    // MARK: - Métodos privados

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

    private static func length(_ parts: [Part], _ widths: [CGFloat], _ more: CGFloat, _ separator: CGFloat) -> CGFloat {
        parts.reduce(CGFloat(max(0, parts.count - 1)) * separator) { length, part in
            if case let .step(index) = part { return length + widths[index] }
            return length + more
        }
    }
}
