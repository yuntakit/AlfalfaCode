import AlfalfaKit
import SwiftUI

/// La columna del panel, a la derecha: se ensancha arrastrando su borde y se esconde con su botón o con ⌥⌘I. Las dos
/// cosas se recuerdan.
struct DetailsPane<Content: View>: View {

    // MARK: - Propiedades

    @ViewBuilder let content: () -> Content

    var body: some View {
        if !hidden {
            content()
                // Con tope y no con ancho fijo: en una ventana estrecha cede lo que la conversación necesita.
                .frame(minWidth: CGFloat(ColumnWidth.panel.minimum), maxWidth: CGFloat(ColumnWidth.panel.clamp(width)))
                .overlay(alignment: .leading) { PaneEdge() }
                .overlay(alignment: .leading) {
                    GeometryReader { area in
                        ColumnResizeHandle(width: $width, column: .panel, of: "del panel", shown: area.size.width)
                            .offset(x: -4)
                    }
                }
        }
    }

    // MARK: - Propiedades privadas

    @AppStorage(Preferences.Key.panelWidth) private var width = ColumnWidth.panel.standard
    @AppStorage(Preferences.Key.panelHidden) private var hidden = false
}

/// La conversación y, si hay, la columna de su derecha. La columna pide su ancho, y la conversación se queda el resto:
/// `HStack` le habría dado al panel la mitad como mucho, o habría dejado a la conversación sin sitio.
struct ConversationWithPane: Layout {

    // MARK: - Constantes

    /// Por debajo de esto, el texto y el cuadro de escribir ya no caben.
    private static let conversationMinimum: CGFloat = 460

    // MARK: - Métodos

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 980, height: 640))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let room = ProposedViewSize(width: max(0, bounds.width - Self.conversationMinimum), height: bounds.height)
        let panes = subviews.dropFirst().map { (view: $0, width: $0.sizeThatFits(room).width) }
        var x = bounds.minX + max(0, bounds.width - panes.reduce(0) { $0 + $1.width })
        subviews.first?.place(at: bounds.origin,
                              proposal: ProposedViewSize(width: x - bounds.minX, height: bounds.height))
        for pane in panes {
            pane.view.place(at: CGPoint(x: x, y: bounds.minY),
                            proposal: ProposedViewSize(width: pane.width, height: bounds.height))
            x += pane.width
        }
    }
}

/// La línea que separa la columna de la derecha. Es de la columna, para irse con ella al esconderla.
struct PaneEdge: View {
    var body: some View { Theme.border.frame(width: 1).allowsHitTesting(false) }
}

/// El botón de la cabecera que esconde y enseña el panel. Como el globo y la terminal, en verde cuando está a la vista:
/// los tres ocupan el mismo sitio.
struct DetailsToggle: View {

    // MARK: - Propiedades

    let browser: BrowserEngine?
    @ObservedObject var terminals: SessionTerminals

    var body: some View {
        if let browser {
            ObservedDetailsToggle(browser: browser, terminals: terminals)
        } else {
            DetailsButton(covered: terminals.isOpen)
        }
    }
}

private struct ObservedDetailsToggle: View {
    @ObservedObject var browser: BrowserEngine
    @ObservedObject var terminals: SessionTerminals

    var body: some View { DetailsButton(covered: browser.isPanelOpen || terminals.isOpen) }
}

struct DetailsButton: View {

    // MARK: - Propiedades

    /// La terminal o el navegador están en su sitio.
    var covered = false

    var body: some View {
        let shown = !hidden && !covered
        Button(action: app.toggleDetails) {
            Image(systemName: "sidebar.right").foregroundStyle(shown ? Theme.alfalfa : Theme.secondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(shown ? "Esconder el panel (⌥⌘I)" : "Enseñar el panel: cambios, contexto y entorno (⌥⌘I)")
        .accessibilityLabel(shown ? "Esconder el panel" : "Enseñar el panel")
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var app: AppModel
    @AppStorage(Preferences.Key.panelHidden) private var hidden = false
}
