import AlfalfaKit
import AppKit

/// Al salir con agentes trabajando se pregunta antes: salir los detiene.
@MainActor
enum QuitQuestion {
    /// Un botón sólo admite una tecla e Intro ya es de «Seguir trabajando»: esta vista sin tamaño le pasa Esc.
    private final class EscapeKey: NSView {
        private weak var button: NSButton?

        init(presses button: NSButton) {
            self.button = button
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.keyCode == 53, let button else { return super.performKeyEquivalent(with: event) }
            button.performClick(nil)
            return true
        }
    }

    /// true si la persona quiere salir de todos modos.
    static func confirm(_ work: UnfinishedWork) -> Bool {
        let alert = NSAlert()
        alert.messageText = work.question
        alert.informativeText = work.explanation
        // Intro y Esc dejan los agentes trabajando; para detenerlos hay que elegirlo.
        let keep = alert.addButton(withTitle: "Seguir trabajando")
        let quit = alert.addButton(withTitle: work.tasks.isEmpty ? "Salir y cerrar" : "Salir y detener")
        quit.hasDestructiveAction = true
        quit.keyEquivalent = ""
        alert.accessoryView = EscapeKey(presses: keep)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
