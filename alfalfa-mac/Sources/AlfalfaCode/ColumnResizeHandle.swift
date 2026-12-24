import AlfalfaKit
import AppKit
import SwiftUI

/// El borde de una columna, como en Claude Code: se arrastra para ensancharla o estrecharla, con el cursor de
/// redimensionar; doble clic vuelve al ancho de siempre.
struct ColumnResizeHandle: View {

    // MARK: - Propiedades

    @Binding var width: Double
    let column: ColumnWidth
    /// «de la barra lateral», «del panel».
    let of: String
    /// Lo que mide a la vista, si puede ser menos que `width` (en una ventana estrecha): se arrastra desde ahí.
    var shown: Double?

    var body: some View {
        Color.clear
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let origin = start ?? shown ?? width
                        start = origin
                        width = column.dragged(from: origin, by: drag.translation.width)
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { width = column.standard }
            .help("Arrastra para cambiar el ancho \(of); doble clic para volver al de siempre")
            .accessibilityElement()
            .accessibilityLabel("Ancho \(of)")
            .accessibilityValue("\(Int(shown ?? width)) puntos")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: width = column.clamp(width + 20)
                case .decrement: width = column.clamp(width - 20)
                @unknown default: break
                }
            }
    }

    // MARK: - Propiedades privadas

    @State private var start: Double?
}
