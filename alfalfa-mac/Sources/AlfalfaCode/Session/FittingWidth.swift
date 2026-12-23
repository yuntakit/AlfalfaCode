import SwiftUI

/// Pinta su contenido según el ancho que le deja la fila, y sólo lo rehace cuando ese ancho cambia.
///
/// `ViewThatFits` monta y desmonta sus versiones cada vez que se repinta la fila: en el pie de una sesión, con el
/// agente trabajando, dejaba la app parada más de la mitad del tiempo. Aquí el contenido va encima de un hueco
/// vacío: lo que mida no cambia el ancho, así que tampoco puede entrar en un bucle.
struct FittingWidth<Content: View>: View {

    // MARK: - Propiedades

    var minWidth: CGFloat = 0
    var alignment: Alignment = .leading
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        Color.clear.frame(minWidth: minWidth, maxWidth: .infinity).frame(height: 24)
            .overlay(alignment: alignment) { content(width).lineLimit(1) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: - Propiedades privadas

    @State private var width = CGFloat.infinity
}
