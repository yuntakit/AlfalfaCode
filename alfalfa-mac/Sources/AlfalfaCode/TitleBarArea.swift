import AlfalfaKit
import AppKit
import SwiftUI

/// La barra de título está oculta y el contenido llega hasta arriba, así que SwiftUI
/// se queda los clics de esa franja. Esta zona la devuelve a la ventana: arrastrar
/// la mueve y el doble clic hace lo mismo que en las demás apps.
struct TitleBarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { TitleBarView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    /// Un control que llega a la franja de arriba: ahí el clic es suyo y no de la ventana. Sin esto, la mitad de
    /// arriba de los botones de la cabecera, la terminal y el navegador no respondía.
    func inTitleBar() -> some View { background(TitleBarControl()) }
}

/// La marca de un control: ocupa lo mismo que él, no se ve ni recibe clics.
private struct TitleBarControl: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { TitleBarControlView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class TitleBarControlView: NSView {

    // MARK: - Propiedades

    static let all = NSHashTable<TitleBarControlView>.weakObjects()

    // MARK: - Métodos

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { Self.all.remove(self) } else { Self.all.add(self) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class TitleBarView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), let superview else { return nil }
        let place = superview.convert(point, to: nil)
        let isControl = TitleBarControlView.all.allObjects.contains { control in
            control.window === window && !control.isHiddenOrHasHiddenAncestor
                && control.convert(control.bounds, to: nil).contains(place)
        }
        return isControl ? nil : hit
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            switch TitleBarDoubleClick.current {
            case .zoom: window.zoom(nil)
            case .minimize: window.miniaturize(nil)
            case .nothing: break
            }
        } else {
            window.performDrag(with: event)
        }
    }
}
