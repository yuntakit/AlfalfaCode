import AlfalfaKit
import AppKit
import SwiftUI

/// Lo que la conversación recuerda para bajar sola con la respuesta. No es estado de la vista: cambia con cada punto
/// de desplazamiento y no tiene que repintar nada.
@MainActor
final class ConversationFollow {

    // MARK: - Constantes

    /// Lo que dura abrir o cerrar algo con un clic, con su animación.
    private static let opening: TimeInterval = 0.5

    // MARK: - Propiedades

    var isFollowing: Bool { rule.isFollowing }
    /// Dónde está la conversación en la ventana, con el origen arriba.
    var frame = CGRect.zero

    // MARK: - Propiedades privadas

    private var rule = EndFollower()
    private var click: TimeInterval = -1
    private var monitor: Any?

    // MARK: - Métodos

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated { self?.clicked(event) }
            return event
        }
    }

    func end() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    /// La persona pidió ir al final o acaba de escribir.
    func follow() {
        click = -1
        rule.follow()
    }

    func stop() { rule.stop() }

    /// true si hay que bajar al final.
    func moved(from old: ScrollExtent, to new: ScrollExtent) -> Bool {
        rule.moved(from: old, to: new, opened: ProcessInfo.processInfo.systemUptime - click < Self.opening)
    }

    // MARK: - Métodos privados

    /// Un clic fuera de la conversación (el cuadro, la barra lateral) no abre nada en ella.
    private func clicked(_ event: NSEvent) {
        guard let height = event.window?.contentView?.frame.height else { return }
        let point = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
        if frame.contains(point) { click = ProcessInfo.processInfo.systemUptime }
    }
}

extension View {
    /// Baja con lo que llega mientras la persona esté abajo. `atBottom`: no hace falta «Ir al final». En macOS 15 lo
    /// dice la geometría del desplazamiento; en macOS 14, la marca del pie.
    @ViewBuilder func followingEnd(_ follow: ConversationFollow, atBottom: Binding<Bool>,
                                   toEnd: @escaping () -> Void) -> some View {
        if #available(macOS 15, *) {
            onScrollGeometryChange(for: ScrollExtent.self) { geometry in
                ScrollExtent(offset: geometry.contentOffset.y, visible: geometry.containerSize.height,
                             content: geometry.contentSize.height)
            } action: { old, new in
                if follow.moved(from: old, to: new) { toEnd() }
                let now = follow.isFollowing
                    || AutoScroll.isAtBottom(offset: new.offset, visible: new.visible, content: new.content)
                if atBottom.wrappedValue != now { atBottom.wrappedValue = now }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { follow.frame = $0 }
            .onAppear(perform: follow.start)
            .onDisappear(perform: follow.end)
        } else {
            self
        }
    }
}
