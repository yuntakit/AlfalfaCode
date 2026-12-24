import AlfalfaKit
import SwiftUI

/// Una fila que baja a otra línea el botón que no cabe. Un `HStack` los estrecha todos y parte su texto cada
/// pocas letras: «Aprob-ar» en la ventana más pequeña con el panel abierto.
struct WrappingRow: Layout {
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 10
    /// Hasta dónde se abre el hueco si todo cabe en una línea y sobra sitio; sin él, siempre `spacing`.
    var maxSpacing: CGFloat?
    /// El hueco entre líneas; sin él, `spacing`.
    var lineSpacing: CGFloat?

    private var gap: CGFloat { lineSpacing ?? spacing }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = sizes(subviews, in: proposal.width)
        let rows = rows(sizes, in: proposal.width)
        let space = spacing(rows, sizes, proposal.width)
        var width = rows.map { self.width(of: $0, sizes, space) }.max() ?? 0
        if let available = proposal.width, available.isFinite, subviews.contains(where: { $0[FillsRow.self] }) {
            width = max(width, available)
        }
        return CGSize(width: width,
                      height: rows.map { height(of: $0, sizes) }.reduce(0, +) + gap * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, in: bounds.width)
        let rows = rows(sizes, in: bounds.width)
        let space = spacing(rows, sizes, bounds.width)
        var y = bounds.minY
        for row in rows {
            let height = height(of: row, sizes)
            let left = max(0, bounds.width - width(of: row, sizes, space))
            let filler = row.first { subviews[$0][FillsRow.self] }
            var x = bounds.minX
            if filler == nil, alignment != .leading { x += alignment == .center ? left / 2 : left }
            for index in row {
                var size = sizes[index]
                if index == filler { size.width += left }
                subviews[index].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading,
                                      proposal: ProposedViewSize(size))
                x += size.width + space
            }
            y += height + gap
        }
    }

    // MARK: - Métodos privados

    /// A su tamaño, salvo el que por sí solo no cabe en la fila.
    private func sizes(_ subviews: Subviews, in available: CGFloat?) -> [CGSize] {
        subviews.map { view in
            let ideal = view.sizeThatFits(.unspecified)
            guard let available, ideal.width > available else { return ideal }
            return view.sizeThatFits(ProposedViewSize(width: available, height: nil))
        }
    }

    private func rows(_ sizes: [CGSize], in available: CGFloat?) -> [Range<Int>] {
        RowWrapping.rows(widths: sizes.map { Double($0.width) }, available: Double(available ?? .infinity),
                         spacing: Double(spacing))
    }

    private func spacing(_ rows: [Range<Int>], _ sizes: [CGSize], _ available: CGFloat?) -> CGFloat {
        // Al preguntar por su tamaño ideal no hay ancho que repartir.
        guard let maxSpacing, rows.count == 1, let available, available.isFinite else { return spacing }
        return CGFloat(RowWrapping.spacing(between: sizes.map { Double($0.width) }, available: Double(available),
                                           from: Double(spacing), upTo: Double(maxSpacing)))
    }

    private func width(of row: Range<Int>, _ sizes: [CGSize], _ space: CGFloat) -> CGFloat {
        sizes[row].map(\.width).reduce(0, +) + space * CGFloat(row.count - 1)
    }

    private func height(of row: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        sizes[row].map(\.height).max() ?? 0
    }
}

// MARK: - El que se queda con lo que sobra

private struct FillsRow: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// En un `WrappingRow`, ocupa lo que quede de su línea; si no cabe ni a su mínimo, baja a la siguiente.
    func fillsRow() -> some View { layoutValue(key: FillsRow.self, value: true) }
}
