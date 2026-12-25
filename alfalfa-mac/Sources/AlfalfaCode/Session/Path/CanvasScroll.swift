import AppKit
import SwiftUI

/// El canvas se mueve con dos dedos y se acerca pellizcando, sin que se vaya lo que hay bajo el cursor.
///
/// Es el desplazamiento de AppKit: el de SwiftUI no deja decir desde dónde se acerca. El dibujo se rehace a cada tamaño en
/// vez de estirarse, y así la letra sale nítida.
struct CanvasScroll<Content: View>: NSViewRepresentable {

    // MARK: - Propiedades

    /// Lo que mide el dibujo al 100 %.
    let size: CGSize
    /// Las tarjetas por fila: si cambian, cada una está en otro sitio.
    let columns: Int
    let zoom: CGFloat
    let setZoom: (CGFloat) -> Void
    /// Entre el tamaño normal y ver el recorrido entero.
    let toggleFit: () -> Void
    /// La tarjeta que tiene que estar a la vista: al abrirse y al elegir otra.
    let target: Int?
    let frames: [CGRect]
    @ViewBuilder let content: () -> Content

    // MARK: - NSViewRepresentable

    func makeNSView(context: Context) -> CanvasScrollView {
        let view = CanvasScrollView()
        view.show(AnyView(content()))
        return view
    }

    func updateNSView(_ view: CanvasScrollView, context: Context) {
        view.setZoom = setZoom
        view.toggleFit = toggleFit
        view.show(AnyView(content()))
        view.lay(size: size, columns: columns, zoom: zoom)
        view.target = target.flatMap { frames.indices.contains($0) ? ($0, frames[$0]) : nil }
        view.reveal()
    }
}

/// Lo que se ve por detrás de las tarjetas: una rejilla de puntos que se mueve y se acerca con ellas.
final class CanvasScrollView: NSScrollView {

    // MARK: - Constantes

    private static let grid: CGFloat = 22
    /// El hueco de abajo para los botones del zoom, que van por encima.
    static let foot: CGFloat = 48

    // MARK: - Propiedades

    var setZoom: ((CGFloat) -> Void)?
    var toggleFit: (() -> Void)?
    var target: (step: Int, frame: CGRect)?
    private let host = NSHostingView(rootView: AnyView(EmptyView()))
    private let board = GridView()
    private var drawing = CGSize.zero
    private var zoom: CGFloat = 1
    private var columns = 0
    private var shown: Int?
    /// El ancho que se veía.
    private var room: CGFloat = 0
    /// El punto del dibujo que no se tiene que mover al cambiar de tamaño, y dónde está en lo que se ve.
    private var anchor: (drawing: CGPoint, visible: CGPoint)?

    // MARK: - Inicializadores

    override init(frame: NSRect) {
        super.init(frame: frame)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        drawsBackground = false
        // Del tamaño que se le da: midiéndose él, cada cambio de una tarjeta volvería a colocar la ventana.
        host.sizingOptions = []
        board.addSubview(host)
        documentView = board
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    // MARK: - Métodos públicos

    func show(_ content: AnyView) { host.rootView = content }

    func lay(size: CGSize, columns: Int, zoom: CGFloat) {
        if columns != self.columns {
            // Colocadas de otra manera, lo que se veía ya no está ahí: hay que volver a enseñar la tarjeta.
            (self.columns, shown, anchor) = (columns, nil, nil)
        } else if zoom != self.zoom, anchor == nil {
            // Con los botones se acerca desde el centro.
            let middle = CGPoint(x: contentView.bounds.width / 2, y: contentView.bounds.height / 2)
            anchor = (place(of: middle), middle)
        }
        (drawing, self.zoom) = (size, zoom)
        fit()
        if let anchor {
            move(to: CGPoint(x: anchor.drawing.x * zoom - anchor.visible.x, y: anchor.drawing.y * zoom - anchor.visible.y))
            self.anchor = nil
        }
    }

    /// Enseña entera la tarjeta elegida, moviendo lo justo. Sólo cuando se elige: después se mira donde se quiera.
    func reveal() {
        guard let target, target.step != shown, contentView.bounds.width > 1 else { return }
        let isFirst = shown == nil
        shown = target.step
        let card = target.frame.scaled(by: zoom).insetBy(dx: -28 * zoom, dy: -28 * zoom), seen = contentView.bounds
        var origin = seen.origin
        if card.maxY > seen.maxY - Self.foot { origin.y = card.maxY - seen.height + Self.foot }
        if card.minY < origin.y { origin.y = card.minY }
        if card.maxX > seen.maxX { origin.x = card.maxX - seen.width }
        if card.minX < origin.x { origin.x = card.minX }
        move(to: origin, animated: !isFirst)
    }

    // MARK: - NSView

    override func layout() {
        super.layout()
        fit()
        let seen = contentView.bounds, before = CGRect(x: seen.minX, y: seen.minY, width: room, height: seen.height)
        room = seen.width
        // Se abrió el panel o encogió la ventana: la tarjeta que se estaba viendo no se queda fuera.
        guard seen.width < before.width, let target, before.intersects(target.frame.scaled(by: zoom)) else { return }
        shown = nil
        reveal()
    }

    override func magnify(with event: NSEvent) {
        let visible = contentView.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: visible.x - contentView.bounds.minX, y: visible.y - contentView.bounds.minY)
        anchor = (place(of: point), point)
        setZoom?(zoom * (1 + event.magnification))
    }

    /// Doble toque con dos dedos.
    override func smartMagnify(with event: NSEvent) { toggleFit?() }

    // MARK: - Métodos privados

    /// El punto del dibujo que hay en ese sitio de lo que se ve.
    private func place(of point: CGPoint) -> CGPoint {
        CGPoint(x: (contentView.bounds.minX + point.x) / zoom, y: (contentView.bounds.minY + point.y) / zoom)
    }

    private func fit() {
        let seen = contentView.bounds.size
        let frame = CGRect(x: 0, y: 0, width: max(seen.width, drawing.width * zoom),
                           height: max(seen.height, drawing.height * zoom + Self.foot))
        guard board.frame != frame || board.spacing != Self.grid * zoom else { return }
        board.spacing = Self.grid * zoom
        board.frame = frame
        host.frame = board.bounds
    }

    private func move(to origin: CGPoint, animated: Bool = false) {
        let limit = CGPoint(x: max(0, board.frame.width - contentView.bounds.width),
                            y: max(0, board.frame.height - contentView.bounds.height))
        let place = CGPoint(x: min(limit.x, max(0, origin.x)), y: min(limit.y, max(0, origin.y)))
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            contentView.scroll(to: place)
            reflectScrolledClipView(contentView)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            contentView.animator().setBoundsOrigin(place)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self.map { $0.reflectScrolledClipView($0.contentView) } }
        }
    }
}

/// La rejilla de puntos: un azulejo que repite la propia capa, sin una vista por punto.
private final class GridView: NSView {
    var spacing: CGFloat = 0 { didSet { if spacing != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    override func updateLayer() {
        guard spacing > 0 else { return }
        let side = spacing, dot = max(1, spacing / 14)
        let tile = NSImage(size: NSSize(width: side, height: side), flipped: true) { area in
            NSColor(Theme.border).setFill()
            NSBezierPath(ovalIn: NSRect(x: area.midX - dot / 2, y: area.midY - dot / 2, width: dot, height: dot)).fill()
            return true
        }
        layer?.backgroundColor = NSColor(patternImage: tile).cgColor
    }
}
