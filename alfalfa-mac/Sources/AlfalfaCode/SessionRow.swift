import AlfalfaKit
import SwiftUI

/// Una sesión en la barra lateral: el dibujo de su estado y el título. El estado sólo se escribe si el color no basta.
struct SessionRow: View {

    // MARK: - Propiedades

    let row: SidebarRow
    let selected: Bool
    /// Otra del grupo empieza igual: se corta por el medio para que se vea también cómo acaba.
    let showsEnding: Bool
    let open: () -> Void

    var body: some View {
        // Todas las filas en el mismo instante, para que «hace 5 minutos» no se quede viejo.
        TimelineView(HalfMinutes()) { context in
            button.help(hint(now: context.date))
        }
    }

    // MARK: - Propiedades privadas

    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var button: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                mark.frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).lineLimit(1).truncationMode(showsEnding ? .middle : .tail)
                    if let agent = row.launchedBy {
                        Text(AgentSessions.caption(folder: row.folder, launchedBy: agent))
                            .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    }
                }
                // Sin un hueco detrás: el título llega hasta el borde de la fila.
                .frame(maxWidth: .infinity, alignment: .leading)
                if row.tone.needsText(withoutColor: withoutColor, reduceMotion: reduceMotion) {
                    StatusTag(status: row.status, tone: row.tone)
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).frame(minHeight: row.launchedBy == nil ? 30 : 42)
            .background(selected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(row.status)
    }

    @ViewBuilder private var mark: some View {
        if row.growth != nil || row.tone == .working {
            // Las sesiones abiertas llevan su alfalfa, del color del estado: se mece despacio mientras trabaja y crece
            // con el contexto. La que trabaja en otro proceso lleva la hoja suelta.
            AlfalfaActivityIcon(phase: row.tone == .working ? .thinking : .done, size: 16, tint: color)
                .environment(\.alfalfaGrowth, row.growth)
        } else {
            // Un punto que late (`symbolEffect`) recolocaba la ventana en cada fotograma: con una sesión trabajando en
            // otro proceso, la app gastaba del 8 al 15 % de CPU en reposo.
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
        }
    }

    private var color: Color {
        switch row.tone {
        case .working: return Theme.alfalfa
        case .attention: return Theme.warning
        case .done: return Theme.done
        case .problem: return Theme.danger
        case .idle: return Theme.muted
        }
    }

    // MARK: - Métodos privados

    private func hint(now: Date) -> String {
        let last = row.tone == .working ? nil : row.last.map(Date.init(timeIntervalSince1970:))
        return SessionHint.text(title: row.title, status: row.status, last: last, now: now)
    }
}
