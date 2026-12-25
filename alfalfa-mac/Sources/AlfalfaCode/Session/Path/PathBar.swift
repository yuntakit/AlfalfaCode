import AlfalfaKit
import SwiftUI

/// La miga de pan: los pasos que ha dado el agente, en el orden en que pasaron, y dónde está ahora. Con la conversación a
/// la vista, pulsar uno lleva a él; con el canvas, lo elige.
struct PathBar: View, Equatable {

    nonisolated static func == (lhs: PathBar, rhs: PathBar) -> Bool { lhs.path == rhs.path && lhs.board === rhs.board }

    // MARK: - Constantes

    private static let height: CGFloat = 38
    /// Lo que ocupa la flecha entre dos pasos.
    private static let separator: CGFloat = 19
    private static let titleLimit: CGFloat = 230

    // MARK: - Propiedades

    let path: PathCrumbs
    @ObservedObject var board: PathBoard
    let choose: (Int) -> Void

    var body: some View {
        // Fuera del GeometryReader: leído dentro, elegir otro paso no lo volvía a pintar.
        let kept = board.isOpen ? board.selected : nil
        HStack(spacing: 10) {
            GeometryReader { area in
                let more = Self.width(moreText(99)) + 20
                // En una ventana estrecha, «volvió a…» se quita antes que cortarlo: también lo dice el canvas.
                let needed = more + Self.separator + (path.crumbs.last.map(width) ?? 0) + returnedWidth + leftWidth
                let showsReturn = path.returned != nil && needed <= area.size.width
                row(PathStrip.fit(path.crumbs.map(width), more: more, separator: Self.separator,
                                  in: area.size.width - leftWidth - (showsReturn ? returnedWidth : 0), keeping: kept),
                    selected: kept, returned: showsReturn ? path.returned : nil)
                    .frame(width: area.size.width, height: area.size.height, alignment: .leading)
            }
            toggle
        }
        .padding(.leading, 17).padding(.trailing, 20)
        .frame(height: Self.height)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recorrido")
    }

    // MARK: - Métodos privados

    private func row(_ parts: [PathStrip.Part], selected: Int?, returned: String?) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { chevron }
                switch part {
                case let .step(step): crumb(path.crumbs[step], isSelected: step == selected)
                case let .more(steps): more(steps)
                }
            }
            if let returned {
                Text(returned).foregroundStyle(Theme.warning).padding(.horizontal, 6)
                    .help("En este paso, el agente " + returned)
            }
            if !path.pending.isEmpty {
                chevron
                Button { board.isOpen = true } label: {
                    Text(left).foregroundStyle(Theme.muted).padding(.horizontal, 5).frame(height: 26)
                }
                .buttonStyle(CrumbStyle(isSelected: false))
                .help(path.pending.joined(separator: "\n"))
                .accessibilityLabel(left + ": " + path.pending.joined(separator: ", "))
                .accessibilityHint("Verlos en el canvas")
            }
        }
        .font(.callout).lineLimit(1)
    }

    private func crumb(_ crumb: PathCrumbs.Crumb, isSelected: Bool) -> some View {
        let isLast = crumb.id == path.crumbs.last?.id
        return Button { choose(crumb.id) } label: {
            HStack(spacing: 7) {
                StepDot(state: crumb.state)
                Text(crumb.shortTitle).fontWeight(isLast ? .semibold : .regular).truncationMode(.tail)
            }
            .foregroundStyle(isLast || isSelected ? Theme.text : Theme.secondary)
            .padding(.horizontal, 7).frame(width: width(crumb), height: 26, alignment: .leading)
        }
        .buttonStyle(CrumbStyle(isSelected: isSelected))
        .help(crumb.title)
        .accessibilityLabel("\(crumb.title), \(crumb.state.spoken)")
        .accessibilityHint(board.isOpen ? "Ver el paso" : "Ir a ese momento de la conversación")
    }

    private func more(_ steps: [Int]) -> some View {
        Menu {
            ForEach(steps, id: \.self) { step in
                Button { choose(step) } label: {
                    Label { Text(path.crumbs[step].title) } icon: { Image(nsImage: StepDot.image(path.crumbs[step].state)) }
                }
            }
            .labelStyle(.titleAndIcon)
        } label: {
            Text(moreText(steps.count)).font(.callout).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 10).frame(height: 22).background(Theme.control, in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(steps.map { path.crumbs[$0].title }.joined(separator: "\n"))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.muted.opacity(0.7))
            .frame(width: Self.separator).accessibilityHidden(true)
    }

    private var toggle: some View {
        Button { board.isOpen.toggle() } label: {
            Image(systemName: board.isOpen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(board.isOpen ? Theme.alfalfa : Theme.secondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(board.isOpen ? "Volver a la conversación (⌥⌘R)" : "Ver el recorrido en un canvas (⌥⌘R)")
        .accessibilityLabel(board.isOpen ? "Volver a la conversación" : "Ver el recorrido en un canvas")
    }

    // MARK: - Medidas

    private var left: String { path.pending.count == 1 ? "queda 1" : "quedan \(path.pending.count)" }

    // Lo que va detrás del último paso.
    private var returnedWidth: CGFloat { path.returned.map { Self.width($0) + 14 } ?? 0 }
    private var leftWidth: CGFloat { path.pending.isEmpty ? 0 : Self.width(left) + Self.separator + 12 }

    private func moreText(_ count: Int) -> String { count == 1 ? "1 paso más" : "\(count) pasos más" }

    private func width(_ crumb: PathCrumbs.Crumb) -> CGFloat {
        min(Self.titleLimit, Self.width(crumb.shortTitle, isBold: crumb.id == path.crumbs.last?.id)) + 32
    }

    private static func width(_ text: String, isBold: Bool = false) -> CGFloat {
        let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
        let font = NSFont.systemFont(ofSize: size, weight: isBold ? .semibold : .regular)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }
}

/// El punto que dice cómo está un paso: verde, hecho; ámbar, a medias; un aro, en curso; gris, por hacer.
struct StepDot: View {
    let state: PathStepState
    var scale: CGFloat = 1

    var body: some View {
        Group {
            switch state {
            case .done: Circle().fill(Theme.done)
            case .halfDone: Circle().fill(Theme.warning)
            case .current: Circle().strokeBorder(Theme.alfalfa, lineWidth: 2.5 * scale).padding(-1 * scale)
            case .pending: Circle().strokeBorder(Theme.muted, lineWidth: 1.2 * scale)
            }
        }
        .frame(width: 9 * scale, height: 9 * scale)
        .accessibilityHidden(true)
    }

    /// El mismo punto para un menú, que sólo admite imágenes.
    static func image(_ state: PathStepState) -> NSImage {
        NSImage(size: NSSize(width: 11, height: 11), flipped: false) { area in
            let isDone = state == .done || state == .halfDone
            let color = NSColor(state == .halfDone ? Theme.warning : state == .pending ? Theme.muted : Theme.done)
            let dot = NSBezierPath(ovalIn: area.insetBy(dx: isDone ? 1 : 2, dy: isDone ? 1 : 2))
            color.set()
            if isDone { dot.fill() } else { dot.lineWidth = state == .current ? 2.5 : 1.2; dot.stroke() }
            return true
        }
    }
}

private struct CrumbStyle: ButtonStyle {
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isSelected ? Theme.selection : isHovered || configuration.isPressed ? Theme.card : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .onHover { isHovered = $0 }
    }
}
