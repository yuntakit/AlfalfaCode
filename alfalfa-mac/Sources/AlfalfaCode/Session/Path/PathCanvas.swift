import AlfalfaKit
import SwiftUI

/// El recorrido dibujado: una tarjeta por paso, unidas en el orden en que pasaron, con las vueltas atrás en ámbar.
struct PathCanvas: View {

    // MARK: - Propiedades

    let path: SessionPath
    let isWorking: Bool
    /// Lo que hace el agente ahora mismo.
    let activity: LiveActivity?
    @ObservedObject var board: PathBoard
    let choose: (Int?) -> Void

    var body: some View {
        GeometryReader { area in
            let layout = PathLayout(path, width: board.width ?? held ?? area.size.width, selected: board.selected)
            CanvasScroll(size: layout.size, columns: layout.columns, zoom: board.zoom, setZoom: board.setZoom,
                         toggleFit: { if board.zoom < 1 { reset() } else { fit(area.size) } },
                         target: board.selected ?? path.current ?? path.steps.last?.id, frames: layout.frames) {
                drawing(layout, zoom: board.zoom) { step in
                    if isPanelHidden, step != nil, !board.isFitted { held = held ?? area.size.width }
                    choose(step)
                }
            }
            .overlay(alignment: .bottom) { controls(area.size) }
            .onChange(of: area.size, initial: true) {
                if let held, area.size.width >= held { self.held = nil }
                if board.isFitted { fit(area.size, keeping: layout.columns) }
            }
            .onChange(of: path.steps.count + path.pending.count) {
                if board.isFitted { fit(area.size, keeping: layout.columns) }
            }
        }
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas del recorrido")
    }

    // MARK: - Propiedades privadas

    /// Elegir un paso con el panel escondido lo abre, y queda menos ancho: con el que había, las tarjetas no cambian de
    /// sitio justo al pulsar una. Vale hasta que vuelve a caber.
    @State private var held: CGFloat?
    @AppStorage(Preferences.Key.panelHidden) private var isPanelHidden = false

    // MARK: - Dibujo

    private func drawing(_ layout: PathLayout, zoom: CGFloat, choose: @escaping (Int?) -> Void) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture { choose(nil) }
            PathArrows(arrows: layout.arrows, additions: layout.additions, zoom: zoom).allowsHitTesting(false)
            PlacedCards(frames: layout.frames.map { $0.scaled(by: zoom) }) {
                ForEach(path.steps) { step in
                    let isCurrent = step.id == path.current
                    StepCard(step: step, state: path.state(of: step, isWorking: isWorking), detail: board.details[step.id],
                             activity: isCurrent && isWorking ? activity : nil, countedUntil: path.clock,
                             companion: path.companion(of: step)?.shortTitle,
                             returns: layout.hidesReturns ? path.returns(from: step.id).count : 0,
                             isSelected: step.id == board.selected, zoom: zoom) { choose(step.id) }
                }
                ForEach(Array(path.pending.enumerated()), id: \.offset) { _, title in PendingCard(title: title, zoom: zoom) }
            }
            ForEach(Array(layout.labels.enumerated()), id: \.offset) { _, label in
                Text(label.text).font(.system(size: 12 * zoom)).lineLimit(1).fixedSize()
                    .foregroundStyle(label.isReturn ? Theme.warning : Theme.secondary)
                    .padding(.horizontal, 7 * zoom).padding(.vertical, 1)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 5 * zoom))
                    // Uno largo en la última columna se corre a la izquierda, por encima de su flecha: fuera no se vería.
                    .alignmentGuide(.leading) { size in
                        let left = label.place.x * zoom - (label.isCentered ? size.width / 2 : 0)
                        return -max(0, min(left, layout.size.width * zoom - size.width))
                    }
                    .alignmentGuide(.top) { size in size.height / 2 - label.place.y * zoom }
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Controles

    private func reset() {
        held = nil
        board.reset()
    }

    private func fit(_ area: CGSize, keeping columns: Int? = nil) {
        held = nil
        board.fit(path, in: CGSize(width: area.width, height: area.height - CanvasScrollView.foot), keeping: columns)
    }

    private func controls(_ area: CGSize) -> some View {
        HStack {
            HStack(spacing: 0) {
                zoomButton("minus", "Alejar") { board.setZoom(((board.zoom * 10).rounded(.up) - 1) / 10) }
                    .disabled(board.zoom <= PathBoard.zooms.lowerBound)
                Button(action: reset) {
                    Text("\(Int((board.zoom * 100).rounded())) %").monospacedDigit().frame(minWidth: 42, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Volver al tamaño normal")
                zoomButton("plus", "Acercar") { board.setZoom(((board.zoom * 10).rounded(.down) + 1) / 10) }
                    .disabled(board.zoom >= PathBoard.zooms.upperBound)
                Theme.cardBorder.frame(width: 1, height: 28)
                Button("Ajustar") { fit(area) }
                    .buttonStyle(.plain).padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                    .help("Ver el recorrido entero")
            }
            .foregroundStyle(Theme.secondary)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.cardBorder))
            Spacer(minLength: 12)
            if area.width > 720 { PathLegend(path: path) }
        }
        .font(.subheadline)
        .padding(.horizontal, 28).padding(.bottom, 16)
    }

    private func zoomButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// Lo que quiere decir cada dibujo. Sólo salen los que hay.
private struct PathLegend: View {
    let path: SessionPath

    var body: some View {
        HStack(spacing: 18) {
            entry("Hecho") { StepDot(state: .done) }
            if path.steps.contains(where: { !$0.isDone && $0.id != path.current }) { entry("A medias") { StepDot(state: .halfDone) } }
            if path.current != nil { entry("En curso") { StepDot(state: .current) } }
            if path.steps.contains(where: \.isAdded) { entry("Paso añadido") { AdditionMark(zoom: 0.95) } }
            if !path.returns.isEmpty {
                entry("Volvió atrás") {
                    Path { $0.addLines([CGPoint(x: 0, y: 3), CGPoint(x: 24, y: 3)]) }
                        .stroke(Theme.warning, style: StrokeStyle(lineWidth: 1.6, dash: [6, 4])).frame(width: 24, height: 6)
                }
            }
        }
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
    }

    private func entry(_ text: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 7) { mark(); Text(text) }.accessibilityElement(children: .combine)
    }
}

/// «⊕»: ese paso no estaba en el plan.
private struct AdditionMark: View {
    let zoom: CGFloat

    var body: some View {
        Image(systemName: "plus").font(.system(size: 8 * zoom, weight: .bold)).foregroundStyle(Theme.text)
            .frame(width: 15 * zoom, height: 15 * zoom)
            .background(Theme.background, in: Circle())
            .overlay(Circle().strokeBorder(Theme.secondary, lineWidth: 1.2 * zoom))
    }
}

// MARK: - Flechas

private struct PathArrows: View {
    let arrows: [PathLayout.Arrow]
    let additions: [CGPoint]
    let zoom: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            lines(arrows.filter { !$0.isReturn && !$0.isPending }, Theme.muted.opacity(0.75))
            lines(arrows.filter { !$0.isReturn && $0.isPending }, Theme.muted.opacity(0.4))
            lines(arrows.filter(\.isReturn), Theme.warning, dash: [6 * zoom, 4 * zoom])
            ForEach(Array(additions.enumerated()), id: \.offset) { _, place in
                AdditionMark(zoom: zoom).position(x: place.x * zoom, y: place.y * zoom)
            }
        }
        .accessibilityHidden(true)
    }

    private func lines(_ arrows: [PathLayout.Arrow], _ color: Color, dash: [CGFloat] = []) -> some View {
        ZStack {
            Path { path in for arrow in arrows { path.addRounded(arrow.points.map { $0.scaled(by: zoom) }, radius: 9 * zoom) } }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5 * zoom, dash: dash))
            Path { path in for arrow in arrows { path.addTip(arrow.points.map { $0.scaled(by: zoom) }, size: 5 * zoom) } }
                .fill(color)
        }
    }
}

private extension Path {
    /// Una línea por esos puntos, con las esquinas redondeadas.
    mutating func addRounded(_ points: [CGPoint], radius: CGFloat) {
        guard let first = points.first, let last = points.last else { return }
        move(to: first)
        for (index, corner) in points.enumerated().dropFirst().dropLast() {
            let before = points[index - 1], after = points[index + 1]
            let room = min(hypot(corner.x - before.x, corner.y - before.y), hypot(after.x - corner.x, after.y - corner.y)) / 2
            addArc(tangent1End: corner, tangent2End: after, radius: min(radius, room))
        }
        addLine(to: last)
    }

    /// La punta de la flecha, al final y hacia donde va.
    mutating func addTip(_ points: [CGPoint], size: CGFloat) {
        guard points.count > 1, let end = points.last else { return }
        let from = points[points.count - 2], length = max(1, hypot(end.x - from.x, end.y - from.y))
        let along = CGVector(dx: (end.x - from.x) / length, dy: (end.y - from.y) / length)
        let front = CGPoint(x: end.x + along.dx * size, y: end.y + along.dy * size)
        let back = CGPoint(x: end.x - along.dx * size * 0.6, y: end.y - along.dy * size * 0.6)
        addLines([front, CGPoint(x: back.x - along.dy * size * 0.8, y: back.y + along.dx * size * 0.8),
                  CGPoint(x: back.x + along.dy * size * 0.8, y: back.y - along.dx * size * 0.8)])
        closeSubpath()
    }
}

/// Cada tarjeta, en su sitio.
private struct PlacedCards: Layout {
    let frames: [CGRect]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

extension CGPoint {
    func scaled(by zoom: CGFloat) -> CGPoint { CGPoint(x: x * zoom, y: y * zoom) }
}

extension CGRect {
    func scaled(by zoom: CGFloat) -> CGRect {
        CGRect(x: minX * zoom, y: minY * zoom, width: width * zoom, height: height * zoom)
    }
}
