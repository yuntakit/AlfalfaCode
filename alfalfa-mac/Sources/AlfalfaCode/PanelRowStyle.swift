import SwiftUI

/// Una fila del panel de la derecha: el dibujo en su columna, para que los textos empiecen a la misma altura.
struct PanelRowStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.frame(width: 18)
            configuration.title
        }
    }
}
