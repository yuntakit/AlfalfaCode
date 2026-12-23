import AlfalfaKit
import SwiftUI

/// Una fila que baja a otra línea el botón que no cabe. Un `HStack` los estrecha todos y parte su texto cada
/// pocas letras: «Aprob-ar» en la ventana más pequeña con el panel abierto.
struct WrappingRow: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = sizes(subviews, in: proposal.width)
        let rows = rows(sizes, in: proposal.width)
        return CGSize(width: rows.map { width(of: $0, sizes) }.max() ?? 0,
                      height: rows.map { height(of: $0, sizes) }.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, in: bounds.width)
        var y = bounds.minY
        for row in rows(sizes, in: bounds.width) {
            let height = height(of: row, sizes)
            var x = bounds.minX
            for index in row {
                subviews[index].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading,
                                      proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += height + spacing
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

    private func width(of row: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        sizes[row].map(\.width).reduce(0, +) + spacing * CGFloat(row.count - 1)
    }

    private func height(of row: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        sizes[row].map(\.height).max() ?? 0
    }
}
