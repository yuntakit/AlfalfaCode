import SwiftUI

/// Una fila de la conversación que recuerda lo que mide.
///
/// La conversación no es una lista perezosa (ver `SessionView`): cada vez que una fila cambia, su `VStack`
/// vuelve a preguntar a todas las demás cuánto miden y dónde se alinean, y cada pregunta baja hasta la
/// última letra del mensaje. Con esto, la fila que no cambió contesta de memoria. SwiftUI vacía la caché
/// (`updateCache`) cuando cambia algo de dentro.
struct MeasuredRow: Layout {

    struct Cache {
        fileprivate var sizes: [Proposal: CGSize] = [:]
    }

    /// `ProposedViewSize` no sirve de clave de un diccionario.
    fileprivate struct Proposal: Hashable {
        let width: CGFloat?
        let height: CGFloat?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let key = Proposal(width: proposal.width, height: proposal.height)
        if let size = cache.sizes[key] { return size }
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        cache.sizes[key] = size
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
}

/// Ocupa el sitio que le dan sin preguntar a su contenido: para las zonas con su propio desplazamiento.
///
/// Al repartir la ventana, SwiftUI pregunta a cada columna cuánto mediría con 0 puntos de ancho y con
/// infinitos, y un `ScrollView` le pasa la pregunta a todo lo que lleva dentro.
struct FillingSpace: Layout {

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions(by: .zero)
        return CGSize(width: max(0, size.width), height: max(0, size.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}
