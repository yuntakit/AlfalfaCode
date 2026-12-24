import AlfalfaKit
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Colores y medidas de la maqueta del dueño: casi negra, con acento verde alfalfa. Los valores están en `Palette`,
/// donde una prueba comprueba que el texto se lee.
enum Theme {
    static let background = Color(hex: Palette.background)
    static let sidebar = background
    static let border = Color(hex: Palette.border)
    static let selection = Color(hex: Palette.selection)
    static let control = Color(hex: Palette.control)
    static let card = Color(hex: Palette.card)
    static let cardBorder = Color(hex: Palette.cardBorder)
    static let field = Color(hex: Palette.field)
    static let composer = Color(hex: Palette.composer)
    static let tray = Color(hex: Palette.tray)
    static let bubble = Color(hex: Palette.bubble)
    static let switchOff = Color(hex: Palette.switchOff)
    static let text = Color(hex: Palette.text)
    static let secondary = Color(hex: Palette.secondary)
    static let muted = Color(hex: Palette.muted)
    static let alfalfa = Color(hex: Palette.alfalfa)
    static let alfalfaLight = Color(hex: Palette.alfalfaLight)
    static let alfalfaTint = Color(hex: Palette.alfalfaTint)
    static let done = Color(hex: Palette.done)
    static let added = Color(hex: Palette.added)
    static let removed = Color(hex: Palette.removed)
    static let warningTint = Color(hex: Palette.warningTint)
    static let dangerTint = Color(hex: Palette.dangerTint)
    static let counter = Color(hex: Palette.counter)
    static let warning = Color(hex: Palette.warning)
    static let danger = Color(hex: Palette.danger)
    static let link = Color(hex: Palette.link)
    static let light = Color(hex: Palette.light)
    static let dark = Color(hex: Palette.dark)
    // La letra de la interfaz son los estilos de macOS, con sus tamaños: `.largeTitle` 26, `.title` 22, `.title2` 17,
    // `.body` 13 (la normal), `.callout` 12, `.subheadline` 11 y `.caption` 10.
    static let mono = Font.system(size: 12.5, design: .monospaced)
    // Conversación, con las medidas de la app de Codex: texto de 15 pt con aire entre
    // líneas y una columna centrada que no pasa de 760 pt.
    static let body = Font.system(size: 15)
    static let bodyLineSpacing: CGFloat = 5
    static let column: CGFloat = 760
    /// El panel de la derecha.
    static let panelWidth: CGFloat = 320
    /// Las opciones de debajo del cuadro de escribir. El tamaño suelto es para medir su texto sin montarlo.
    static let trayFont = Font.callout
    static let traySize = NSFont.preferredFont(forTextStyle: .callout).pointSize
    /// Lo que se escribe en el cuadro, algo mayor que la interfaz.
    static let composerFont = Font.system(size: 14)
}

/// Hoja de alfalfa: los mismos trazos que el icono de la maqueta (rejilla de 24).
struct LeafShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let k = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        path.move(to: p(12, 21)); path.addLine(to: p(12, 10))
        path.move(to: p(12, 13))
        path.addCurve(to: p(5, 6), control1: p(8, 13), control2: p(5, 10.5))
        path.addCurve(to: p(12, 13), control1: p(9.5, 6), control2: p(12, 8.5))
        path.closeSubpath()
        path.move(to: p(12, 10))
        path.addCurve(to: p(19, 3.5), control1: p(12, 6), control2: p(14.5, 3.5))
        path.addCurve(to: p(12, 10), control1: p(19, 8), control2: p(16, 10))
        path.closeSubpath()
        return path
    }
}

struct LeafIcon: View {
    var size: CGFloat = 18
    var body: some View {
        LeafShape()
            .stroke(Theme.alfalfa, style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// La hoja en su recuadro, la imagen de la pantalla «Nuevo encargo».
struct LeafBadge: View {
    var size: CGFloat = 92
    var body: some View {
        LeafIcon(size: size * 0.66)
            .frame(width: size, height: size)
            .background(Theme.alfalfaTint, in: RoundedRectangle(cornerRadius: size * 0.22))
    }
}

// MARK: - Letra sobre el verde

private struct OnAlfalfa: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlActiveState) private var activeState

    /// En una ventana que no está delante el sistema pinta el botón de gris: ahí se lee la letra clara, no la oscura.
    private var color: Color {
        guard isEnabled else { return Theme.muted }
        return activeState == .inactive ? Theme.text : Theme.dark
    }

    func body(content: Content) -> some View { content.foregroundStyle(color) }
}

extension View {
    /// Para la etiqueta de un botón relleno de verde: en el blanco del sistema no se leería (2,1:1).
    func onAlfalfa() -> some View { modifier(OnAlfalfa()) }
}
