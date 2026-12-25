import AlfalfaKit
import SwiftUI

/// Un paso en el canvas: qué es, cómo está, a qué llegó y, abajo, lo que hizo en números.
struct StepCard: View {

    // MARK: - Propiedades

    let step: PathStep
    let state: PathStepState
    let detail: StepDetail?
    /// Lo que hace ahora mismo, si es el paso en curso.
    let activity: LiveActivity?
    /// La hora hasta la que está contado su tiempo.
    let countedUntil: Double
    /// El paso con el que se hizo, si se dio por hecho sin pasar por él.
    let companion: String?
    /// Cuántas veces volvió atrás desde aquí; 0 si sus flechas ya están dibujadas.
    let returns: Int
    let isSelected: Bool
    /// Todo se mide con él: estirar el dibujo dejaría la letra borrosa.
    let zoom: CGFloat
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                heading
                if let activity { live(activity).padding(.top, 6 * zoom).padding(.leading, 18 * zoom) }
                if let gist {
                    Text(gist).font(.system(size: 12 * zoom)).lineSpacing(1.5 * zoom)
                        .foregroundStyle(Theme.secondary).lineLimit(activity == nil ? 4 : 3).multilineTextAlignment(.leading)
                        .padding(.top, (activity == nil ? 6 : 3) * zoom).padding(.leading, 18 * zoom)
                }
                Spacer(minLength: 4 * zoom)
                foot.padding(.leading, 18 * zoom)
            }
            .padding(.horizontal, 14 * zoom).padding(.top, 13 * zoom).padding(.bottom, 12 * zoom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isSelected ? Theme.alfalfaTint : Theme.card, in: shape)
        .overlay(shape.strokeBorder(border, lineWidth: (isSelected ? 1.5 : 1) * zoom))
        .onHover { isHovered = $0 }
        .help(step.title)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Propiedades privadas

    @State private var isHovered = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12 * zoom) }
    private var border: Color { isSelected ? Theme.alfalfa : isHovered ? Theme.muted.opacity(0.7) : Theme.cardBorder }

    /// A qué llegó, lo último que contó o, si no contó nada, lo que hizo.
    private var gist: String? {
        if let gist = step.gist { return gist }
        if let companion { return "Se hizo junto con «\(companion)»." }
        return detail.flatMap { $0.summary.isEmpty ? nil : $0.summary + "." }
    }

    private var spoken: String {
        var parts = ["Paso \(step.id + 1), \(step.title)", state.spoken]
        if step.isAdded { parts.append("añadido") }
        if let detail, detail.actions > 0 { parts.append(count(detail.actions, "acción", "acciones")) }
        if let detail, detail.failureCount > 0 { parts.append(count(detail.failureCount, "fallo", "fallos")) }
        if let gist { parts.append(gist) }
        return parts.joined(separator: ", ")
    }

    // MARK: - Partes

    private var heading: some View {
        HStack(alignment: .top, spacing: 9 * zoom) {
            StepDot(state: state, scale: zoom).padding(.top, 4 * zoom)
            Text(step.title).font(.system(size: 13 * zoom, weight: .semibold)).foregroundStyle(Theme.text)
                .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            SecondTicker(since: activity == nil ? nil : countedUntil, active: activity != nil && activity?.phase != .waiting) { now in
                let live = activity == nil ? 0 : max(0, now.timeIntervalSince1970 - countedUntil)
                if step.worked + live >= 1 { Text(PathStep.roughly(step.worked + live)) }
            }
            .font(.system(size: 11 * zoom)).monospacedDigit().foregroundStyle(Theme.muted).fixedSize().padding(.top, 1.5 * zoom)
        }
    }

    private func live(_ activity: LiveActivity) -> some View {
        HStack(alignment: .top, spacing: 6 * zoom) {
            AlfalfaActivityIcon(phase: activity.phase, size: 14 * zoom)
            Text(activity.phrase).font(.system(size: 12 * zoom)).lineLimit(2).multilineTextAlignment(.leading)
                .foregroundStyle(activity.phase == .waiting ? Theme.warning : Theme.alfalfa)
        }
    }

    private var foot: some View {
        HStack(spacing: 11 * zoom) {
            if let detail {
                if detail.actions > 0 { Text(count(detail.actions, "acción", "acciones")) }
                if detail.added + detail.removed > 0 { LineCount(added: detail.added, removed: detail.removed) }
                if detail.failureCount > 0 {
                    Text(count(detail.failureCount, "fallo", "fallos")).foregroundStyle(Theme.danger)
                }
                if !detail.images.isEmpty { mark("photo", detail.images.count) }
                if !detail.agents.isEmpty { mark("person.2", detail.agents.count) }
            }
            if returns > 0 { mark("arrow.uturn.backward", returns).foregroundStyle(Theme.warning).help("Volvió atrás \(returns) veces") }
        }
        .font(.system(size: 11 * zoom)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
        .frame(height: 14 * zoom)
    }

    private func mark(_ symbol: String, _ number: Int) -> some View {
        HStack(spacing: 4 * zoom) { Image(systemName: symbol).font(.system(size: 10 * zoom)); Text("\(number)") }
    }

    private func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number) \(number == 1 ? one : many)" }
}

/// Un paso del plan que aún no ha empezado.
struct PendingCard: View {
    let title: String
    let zoom: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 9 * zoom) {
            StepDot(state: .pending, scale: zoom).padding(.top, 4 * zoom)
            Text(title).font(.system(size: 13 * zoom)).foregroundStyle(Theme.muted).lineLimit(4).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14 * zoom).padding(.vertical, 13 * zoom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 12 * zoom))
        .overlay(RoundedRectangle(cornerRadius: 12 * zoom)
            .strokeBorder(Theme.cardBorder, style: StrokeStyle(lineWidth: zoom, dash: [5 * zoom, 4 * zoom])))
        .help(title)
        .accessibilityElement(children: .ignore).accessibilityLabel(title + ", por hacer")
    }
}

/// «+80 −3».
struct LineCount: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 4) {
            if added > 0 { Text("+\(added)").foregroundStyle(Theme.done) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(Theme.danger) }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) líneas añadidas, \(removed) quitadas")
    }
}
