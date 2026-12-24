import Foundation

/// Los colores de la app, en `0xRRGGBB`, y cuánto destaca uno sobre otro.
///
/// `Theme` los pinta. Están aquí para poder medirlos (`PaletteTests`): un verde que destaca como dibujo puede dejar sin
/// leer el texto que lleva encima.
public enum Palette {

    // MARK: - Superficies

    /// El mismo en las tres columnas: las separa una línea, no un tono.
    public static let background: UInt32 = 0x131313
    public static let card: UInt32 = 0x1F1F1F
    /// Código y campos: se distinguen del fondo y también dentro de una tarjeta.
    public static let field: UInt32 = 0x181818
    /// El cuadro de escribir y la bandeja de opciones que asoma por debajo.
    public static let composer: UInt32 = 0x212121
    public static let tray: UInt32 = 0x1B1B1B
    /// La fila elegida y los botones neutros.
    public static let selection: UInt32 = 0x39393B
    public static let bubble: UInt32 = 0x2B2B2D
    /// El verde muy oscuro de la carpeta elegida y del recuadro de la hoja.
    public static let alfalfaTint: UInt32 = 0x162416
    /// Las líneas añadidas y quitadas de un diff.
    public static let added: UInt32 = 0x18321B
    public static let removed: UInt32 = 0x3B1E1C

    /// Todo lo que puede llevar texto encima.
    public static let surfaces = [background, card, field, composer, tray, selection, bubble, alfalfaTint, added,
                                  removed]

    // MARK: - Líneas

    public static let border: UInt32 = 0x2F2F2F
    public static let cardBorder: UInt32 = 0x3D3D3F
    /// Un interruptor apagado.
    public static let switchOff: UInt32 = 0x4F4F4F

    // MARK: - Texto

    public static let text: UInt32 = 0xF5F5F5
    public static let secondary: UInt32 = 0xC4C4C8
    public static let muted: UInt32 = 0xA6A6AB
    public static let alfalfa: UInt32 = 0x69D278
    public static let alfalfaLight: UInt32 = 0x7FDD8B
    public static let warning: UInt32 = 0xF0C244
    public static let danger: UInt32 = 0xF58D7E
    public static let link: UInt32 = 0x7BA7F0

    /// Los que se usan para escribir sobre cualquiera de las superficies.
    public static let texts = [text, secondary, muted, alfalfa, alfalfaLight, warning, danger, link]

    // MARK: - Botones y puntos

    /// El botón principal y lo que se escribe sobre él y sobre el verde.
    public static let light: UInt32 = 0xF2F2F2
    public static let dark: UInt32 = 0x131313
    /// El punto de una sesión terminada, más apagado que la hoja de la que trabaja. También el círculo del nombre.
    public static let done: UInt32 = 0x4EA65B

    // MARK: - Métodos públicos

    /// La relación de contraste de las WCAG, de 1 a 21. El texto necesita 4,5; un dibujo, 3.
    public static func contrast(_ one: UInt32, _ other: UInt32) -> Double {
        let (a, b) = (luminance(one), luminance(other))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    // MARK: - Métodos privados

    private static func luminance(_ color: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let value = Double((color >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }
}
