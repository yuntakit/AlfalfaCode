import AlfalfaKit
import SwiftUI

/// El canvas de una sesión: si está a la vista, qué paso se mira, a qué tamaño, y el detalle de cada uno.
///
/// Va aparte de la sesión para que elegir un paso o acercarse no repinte la conversación.
@MainActor
final class PathBoard: ObservableObject {

    // MARK: - Constantes

    static let zooms: ClosedRange<CGFloat> = 0.4...1.6
    /// Entre una lectura y la siguiente mientras el agente trabaja: cada cosa que hace cambia el paso en curso.
    private static let interval: Duration = .seconds(1.5)

    // MARK: - Propiedades

    @Published var isOpen = false
    /// El paso que se mira; nil, todo el recorrido.
    @Published var selected: Int?
    @Published private(set) var zoom: CGFloat = 1
    /// El ancho con el que se colocan las tarjetas para verlas todas; nil, el del canvas.
    @Published private(set) var width: CGFloat?
    /// Se ve el recorrido entero, y así tiene que seguir aunque cambie el hueco o haya más pasos.
    private(set) var isFitted = false
    /// El elemento al que tiene que ir la conversación, que lo borra al llegar.
    @Published var destination: Int?
    @Published private(set) var details: [Int: StepDetail] = [:]
    /// Los archivos que tocó la sesión, comparando el principio con cómo están; nil hasta que se lee.
    @Published private(set) var outcome: [StepFile]?

    private struct Reading {
        let timeline: Timeline
        let copies: SessionCopies?
    }

    /// De qué versión de cada paso es su detalle.
    private var read: [Int: PathStep] = [:]
    private var next: Reading?
    private var reader: Task<Void, Never>?

    // MARK: - Métodos públicos

    func setZoom(_ value: CGFloat) {
        isFitted = false
        zoom = min(Self.zooms.upperBound, max(Self.zooms.lowerBound, value))
    }

    /// Coloca las tarjetas para ver el recorrido entero en ese hueco. `columns`: las que ya van por fila.
    func fit(_ path: SessionPath, in area: CGSize, keeping columns: Int?) {
        let best = PathLayout.fitting(path, in: area, keeping: columns)
        width = best.width
        setZoom(best.zoom)
        isFitted = true
    }

    /// Vuelve al tamaño normal.
    func reset() {
        width = nil
        setZoom(1)
    }

    /// Cierra el canvas y lleva la conversación a ese paso.
    func go(to item: Int?) {
        isOpen = false
        destination = item
    }

    /// Lee lo que pasó en los pasos que han cambiado. Las salidas de un paso largo son megabytes: va fuera del hilo
    /// principal, de uno en uno y empezando por el que se mira.
    func refresh(_ timeline: Timeline, copies: SessionCopies?) {
        next = Reading(timeline: timeline, copies: copies)
        guard reader == nil else { return }
        reader = Task { [weak self] in
            while let self, let reading = self.next, self.isOpen {
                self.next = nil
                await self.read(reading)
                try? await Task.sleep(for: Self.interval)
            }
            self?.reader = nil
        }
    }

    // MARK: - Métodos privados

    private func read(_ reading: Reading) async {
        let items = reading.timeline.items, copies = reading.copies
        let stale = reading.timeline.path.steps.filter { read[$0.id] != $0 }
        for step in stale.filter({ $0.id == selected }) + stale.filter({ $0.id != selected }) {
            let detail = await Task.detached(priority: .userInitiated) { StepDetail(step, in: items, copies: copies) }.value
            read[step.id] = step
            if details[step.id] != detail { details[step.id] = detail }
        }
        guard !stale.isEmpty || outcome == nil else { return }
        let files = await Task.detached(priority: .utility) { StepDetail.outcome(of: items, copies: copies) }.value
        if outcome != files { outcome = files }
    }
}
