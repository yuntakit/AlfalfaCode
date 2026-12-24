import AppKit
import SwiftUI

extension View {
    /// El cursor, ya puesto en el cuadro de escribir al abrir la pantalla y cada vez que algo lo pide (`calls`): ⌘N,
    /// o Esc en «Buscar». `onOpen` dice si al abrir le toca a él: con la terminal abierta, el teclado es de ella.
    /// `enabled`, si se puede escribir: al detener al agente el cuadro se apaga un momento y pierde el cursor.
    func focusedOnOpen(_ focused: FocusState<Bool>.Binding, calls: Int, onOpen: Bool = true,
                       enabled: Bool = true) -> some View {
        modifier(ComposerFocus(focused: focused, calls: calls, onOpen: onOpen, enabled: enabled))
    }
}

private struct ComposerFocus: ViewModifier {

    // MARK: - Propiedades

    let focused: FocusState<Bool>.Binding
    let calls: Int
    let onOpen: Bool
    let enabled: Bool

    // MARK: - Propiedades privadas

    /// Ningún campo ni texto tiene el teclado: dárselo al cuadro no se lo quita a nadie.
    private var nobodyHasIt: Bool { MainWindow.current.map { $0.firstResponder === $0 } ?? false }

    // MARK: - Métodos públicos

    func body(content: Content) -> some View {
        content
            .onAppear { if onOpen { take() } }
            .onChange(of: calls) { take() }
            .onChange(of: enabled) { _, now in if now, nobodyHasIt { take() } }
    }

    // MARK: - Métodos privados

    /// En la vuelta siguiente: recién aparecido, el campo todavía no está en la ventana. Si aun así es pronto (la
    /// pantalla anterior se está yendo con el foco), se vuelve a pedir.
    private func take(tries: Int = 5) {
        DispatchQueue.main.async {
            focused.wrappedValue = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                guard focused.wrappedValue, let editor = MainWindow.current?.firstResponder as? NSTextView,
                      editor.isFieldEditor else {
                    if tries > 1 { take(tries: tries - 1) }
                    return
                }
                moveToEnd(editor)
            }
        }
    }

    /// Un campo que recibe el foco por código queda con todo su texto elegido: la primera letra borraría el borrador.
    private func moveToEnd(_ editor: NSTextView) {
        guard editor.selectedRange().length > 0 else { return }
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    }
}
