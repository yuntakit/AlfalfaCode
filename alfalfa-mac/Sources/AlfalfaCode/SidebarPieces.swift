import AlfalfaKit
import SwiftUI

/// El nombre de la app, arriba de la barra lateral.
struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 10) {
            LeafIcon(size: 24)
            Text("AlfalfaCode").font(.title2.weight(.medium)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .padding(.horizontal, 8).frame(height: 30)
    }
}

/// Cuántos hay, junto a un texto que ya lo dice: es para verlo de un vistazo y VoiceOver no lo repite.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.text)
            .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 18)
            .background(Theme.counter, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// El estado de una sesión, escrito en su etiqueta. Sólo sale donde el color no basta (`SessionTone.needsText`).
struct StatusTag: View {

    // MARK: - Propiedades

    let status: String
    let tone: SidebarRow.Tone

    var body: some View {
        Text(SessionTag.text(status)).font(.caption.weight(.medium)).foregroundStyle(Theme.text)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 7).frame(height: 18)
            .background(background, in: RoundedRectangle(cornerRadius: 6))
            // La fila ya lo dice como su valor.
            .accessibilityHidden(true)
    }

    // MARK: - Propiedades privadas

    private var background: Color {
        switch tone {
        case .attention: return Theme.warningTint
        case .problem: return Theme.dangerTint
        case .working, .done, .idle: return Theme.counter
        }
    }
}
