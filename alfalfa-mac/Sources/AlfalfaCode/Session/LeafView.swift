import AlfalfaKit
import AppKit
import SwiftUI

/// Pinta la alfalfa del indicador en su propia capa, fuera del ciclo de SwiftUI.
///
/// Con `TimelineView`, cada fotograma de este dibujo de 16 pt volvía a medir y colocar la ventana
/// entera, 30 veces por segundo y más caro cuanto más larga la conversación: la app gastaba más de
/// medio procesador mientras el agente trabajaba. Aquí un fotograma sólo cambia los píxeles de su capa.
struct LeafView: NSViewRepresentable {
    let look: LeafLook

    func makeNSView(context: Context) -> LeafLayerView { LeafLayerView(look: look) }

    func updateNSView(_ view: LeafLayerView, context: Context) { view.look = look }
}

/// Lo que se pinta: si no cambia, la capa se queda como está.
struct LeafLook: Equatable {
    var phase: LiveActivity.Phase
    /// Cuánto ha crecido la planta (0…1); nil es la hoja suelta.
    var growth: Double?
    var animated: Bool
    var color: Color
    var flower: Color
    var reduceMotion: Bool
}

/// La vista de AppKit con la capa. El reloj sólo corre si la hoja se anima (o la planta está
/// creciendo) y su ventana se ve: con otra app delante, minimizada o en otro escritorio no gasta nada.
final class LeafLayerView: NSView {

    // MARK: - Constantes

    /// Lo que tarda la planta en crecer hasta su tamaño nuevo (o en rebrotar tras compactar).
    private static let growthDuration = 1.6
    private static let rate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

    // MARK: - Propiedades

    var look: LeafLook {
        didSet {
            guard look != oldValue else { return }
            if look.color != oldValue.color || look.flower != oldValue.flower { resolveColors() }
            if let from = oldValue.growth, let to = look.growth, from != to {
                let now = Self.now
                growing = look.reduceMotion ? nil : (from: shownGrowth(at: now) ?? from, to: to, start: now)
            } else if look.growth == nil {
                growing = nil
            }
            updateClock()
            render()
        }
    }

    override var isFlipped: Bool { true }

    // MARK: - Propiedades privadas

    private let drawing = CALayer()
    private var pixels: CGContext?
    private var leaf = CGColor(gray: 0, alpha: 0)
    private var flower = CGColor(gray: 0, alpha: 0)
    private var growing: (from: Double, to: Double, start: Double)?
    private var clock: CADisplayLink?
    private var occlusion: NSObjectProtocol?

    private static var now: Double { Date().timeIntervalSinceReferenceDate }

    private var onScreen: Bool { window?.occlusionState.contains(.visible) ?? false }

    // MARK: - Inicializadores

    init(look: LeafLook) {
        self.look = look
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(drawing)
        resolveColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LeafLayerView se crea desde LeafView") }

    deinit {
        clock?.invalidate()
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
    }

    // MARK: - NSView

    /// El dibujo no recibe clics: son del botón o la fila que lo lleva.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard drawing.frame != bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawing.frame = bounds
        CATransaction.commit()
        render()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        render()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        // El reloj es de la pantalla de su ventana: en otra ventana, otro reloj.
        clock?.invalidate()
        clock = nil
        guard let window else { return }
        occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.updateClock() } }
        updateClock()
        render()
    }

    // MARK: - Métodos privados

    private func resolveColors() {
        leaf = NSColor(look.color).cgColor
        flower = NSColor(look.flower).cgColor
    }

    private func updateClock() {
        let runs = (look.animated || growing != nil) && onScreen
        if runs, clock == nil {
            let link = displayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = Self.rate
            link.add(to: .main, forMode: .common)
            clock = link
        }
        clock?.isPaused = !runs
    }

    @objc private func tick(_ link: CADisplayLink) {
        render()
        if let growing, Self.now - growing.start >= Self.growthDuration {
            self.growing = nil
            updateClock()
        }
    }

    /// El crecimiento que toca pintar: durante la transición, uno intermedio (las hojas nuevas asoman
    /// y se abren).
    private func shownGrowth(at time: Double) -> Double? {
        guard let target = look.growth else { return nil }
        guard let growing else { return target }
        let progress = min(1, max(0, (time - growing.start) / Self.growthDuration))
        return growing.from + (growing.to - growing.from) * progress * progress * (3 - 2 * progress)
    }

    private func render() {
        let size = bounds.size
        let scale = window?.backingScaleFactor ?? 2
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 1024, height <= 1024 else { return }
        if pixels?.width != width || pixels?.height != height {
            pixels = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let pixels else { return }
        pixels.clear(CGRect(x: 0, y: 0, width: width, height: height))
        pixels.saveGState()
        // Como en SwiftUI, la y crece hacia abajo.
        pixels.translateBy(x: 0, y: CGFloat(height))
        pixels.scaleBy(x: scale, y: -scale)
        let time = Self.now
        let pen = LeafPen(context: pixels)
        if let growth = shownGrowth(at: time) {
            AlfalfaPlantDrawing(plant: AlfalfaPlant(growth: growth), phase: look.animated ? look.phase : .done, time: time,
                                reduceMotion: look.reduceMotion, leaf: leaf, flower: flower).draw(with: pen, size: size)
        } else {
            AlfalfaLeafDrawing(phase: look.animated ? look.phase : .done, time: time, reduceMotion: look.reduceMotion,
                               leaf: leaf).draw(with: pen, size: size)
        }
        pixels.restoreGState()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawing.contentsScale = scale
        drawing.contents = pixels.makeImage()
        CATransaction.commit()
    }
}
