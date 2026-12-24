import AppKit
import SwiftUI

extension View {
    /// ⇧↩ salta de línea en un campo de varias líneas, como ya hace ⌥↩. Sin esto, `TextField` lo trata como ↩: manda
    /// el mensaje a medias o, si no envía, selecciona todo el texto.
    func newlineOnShiftReturn() -> some View { modifier(NewlineKey()) }
}

private struct NewlineKey: ViewModifier {

    /// ↩ y el Intro del teclado numérico.
    private static let keys: Set<KeyEquivalent> = [.return, KeyEquivalent("\u{3}")]

    func body(content: Content) -> some View {
        content.onKeyPress(keys: Self.keys, phases: [.down, .repeat]) { press in
            // La ventana es la de la pulsación. A medio componer un acento o un carácter, ↩ es del método de entrada.
            guard press.modifiers.contains(.shift), press.modifiers.isDisjoint(with: [.command, .control]),
                  let window = NSApp.currentEvent?.window ?? NSApp.keyWindow,
                  let editor = window.firstResponder as? NSTextView, !editor.hasMarkedText()
            else { return .ignored }
            editor.insertNewlineIgnoringFieldEditor(nil)
            return .handled
        }
    }
}
