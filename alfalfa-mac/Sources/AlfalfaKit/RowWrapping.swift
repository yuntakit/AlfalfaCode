/// Qué hacer con una fila que no cabe entera: bajar botones a otra línea (`WrappingRow`) o elegir una versión más
/// corta (`FittingWidth`).
public enum RowWrapping {

    /// Las posiciones de cada línea. Lo que no cabe baja entero a la siguiente; uno más ancho que la fila va solo.
    public static func rows(widths: [Double], available: Double, spacing: Double) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0, used = 0.0
        for (index, width) in widths.enumerated() {
            let needed = index == start ? width : used + spacing + width
            // Medio punto de margen: SwiftUI redondea los anchos al píxel.
            if index > start, needed > available + 0.5 {
                rows.append(start..<index)
                start = index
                used = width
            } else {
                used = needed
            }
        }
        if start < widths.count { rows.append(start..<widths.count) }
        return rows
    }

    /// El hueco entre los de una línea: lo que sobra se reparte entre ellos, sin pasar de `maximum`. Con poco sitio se
    /// juntan antes de bajar a otra línea.
    public static func spacing(between widths: [Double], available: Double, from minimum: Double,
                               upTo maximum: Double) -> Double {
        guard widths.count > 1 else { return minimum }
        let free = (available - widths.reduce(0, +)) / Double(widths.count - 1)
        return max(minimum, min(maximum, free))
    }

    /// De varias versiones de una fila, de la más completa a la más corta, la primera que cabe; si ninguna, la última.
    public static func firstFitting(_ widths: [Double], in available: Double) -> Int {
        widths.firstIndex { $0 <= available } ?? max(widths.count - 1, 0)
    }
}
