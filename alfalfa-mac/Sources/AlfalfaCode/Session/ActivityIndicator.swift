import AlfalfaKit
import AppKit
import SwiftUI

/// La alfalfa del indicador de actividad, nítida a 14–24 pt.
///
/// Dentro de una sesión (`\.alfalfaGrowth` con valor) es la planta que crece con el contexto:
/// brote al empezar, en flor cerca de la compactación (ver `AlfalfaPlant`). Sin ese valor es la
/// hoja trifoliada suelta de siempre. Pensando y trabajando se anima (ver `LeafMotion`);
/// esperando un permiso queda quieta en ámbar y al terminar, quieta en verde.
///
/// La pinta `LeafView`, en su propia capa: su reloj se para cuando la ventana no se ve y en las
/// fases quietas, y sus fotogramas no redibujan la conversación.
struct AlfalfaActivityIcon: View {

    // MARK: - Propiedades

    let phase: LiveActivity.Phase
    var size: CGFloat = 16
    /// Otro color en vez del de la fase (la barra lateral pinta la planta con el del estado).
    var tint: Color?

    var body: some View {
        // Al cambiar el contexto la planta crece (o rebrota tras compactar) poco a poco: las hojas
        // nuevas se despliegan. Con «Reducir movimiento», de golpe.
        LeafView(look: LeafLook(phase: phase, growth: growth, animated: LeafMotion.isAnimated(phase), color: color,
                                flower: flower, reduceMotion: reduceMotion))
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: - Propiedades privadas

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.alfalfaGrowth) private var growth

    private var color: Color {
        if let tint { return tint }
        let light = colorScheme == .light
        switch phase {
        // En claro, tonos más oscuros: el verde de la marca sobre blanco no llega a 3:1.
        case .waiting: return light ? Color(hex: 0xA86B12) : Theme.warning
        default: return light ? Color(hex: 0x3B8F45) : Theme.alfalfa
        }
    }

    /// Las flores de la alfalfa son violeta; esperando permiso, todo en ámbar.
    private var flower: Color {
        if phase == .waiting { return color }
        return colorScheme == .light ? Color(hex: 0x7452BD) : Color(hex: 0xB49AEB)
    }
}

/// La fila viva: hoja animada, frase en gerundio, tiempo transcurrido y, si se puede abrir,
/// el triángulo. VoiceOver lee «Pensando, 38 segundos» al llegar a ella, sin anunciar cada
/// segundo.
struct LiveActivityRow: View {

    // MARK: - Propiedades

    let activity: LiveActivity
    /// Con valor, la fila se abre y se cierra (las llamadas del grupo); sin él, no lleva triángulo.
    var expanded: Binding<Bool>?

    var body: some View {
        SecondTicker(since: activity.since, active: visible && activity.phase != .done) { now in
            if let expanded {
                Button { withAnimation(.easeOut(duration: 0.15)) { expanded.wrappedValue.toggle() } } label: {
                    content(now: now, chevron: expanded.wrappedValue)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(activity.spoken(at: now))
                .accessibilityHint(expanded.wrappedValue ? "Plegar las llamadas" : "Ver cada llamada")
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                content(now: now, chevron: nil)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(activity.spoken(at: now))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .background(WindowVisibilityReader(visible: $visible))
    }

    // MARK: - Propiedades privadas

    @State private var visible = true

    // MARK: - Métodos privados

    private func content(now: Date, chevron open: Bool?) -> some View {
        HStack(spacing: 8) {
            AlfalfaActivityIcon(phase: activity.phase, size: 16)
            Text(activity.phrase).font(.system(size: 14))
                .foregroundStyle(activity.phase == .waiting ? Theme.warning : Theme.secondary)
                .lineLimit(1).truncationMode(.middle)
            if let seconds = activity.elapsed(at: now) {
                Text(ElapsedTime.text(seconds)).font(.system(size: 13)).monospacedDigit()
                    .foregroundStyle(Theme.muted).fixedSize()
            }
            if let open {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.muted).rotationEffect(.degrees(open ? 90 : 0))
            }
        }
        .padding(.vertical, 6).contentShape(Rectangle())
    }
}

/// Vuelve a pintar su contenido cada segundo desde `since` mientras está `active`. La hora
/// sale de los eventos: el contador no se reinicia aunque la vista se vuelva a crear.
struct SecondTicker<Content: View>: View {
    let since: Double?
    let active: Bool
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if active, let since {
            TimelineView(.periodic(from: Date(timeIntervalSince1970: since), by: 1)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}

/// Dice si la ventana de la vista se ve: con otra app delante, minimizada o en otro escritorio
/// los relojes de la fila viva se paran.
struct WindowVisibilityReader: NSViewRepresentable {
    final class ObservingView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in self?.report() }
            report()
        }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            // Fuera del pase de pintado: cambiar el estado ahí avisa de un ciclo.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }

    @Binding var visible: Bool

    func makeNSView(context: Context) -> ObservingView {
        let view = ObservingView()
        view.onChange = { visible = $0 }
        return view
    }

    func updateNSView(_ view: ObservingView, context: Context) {
        view.onChange = { if visible != $0 { visible = $0 } }
    }
}
