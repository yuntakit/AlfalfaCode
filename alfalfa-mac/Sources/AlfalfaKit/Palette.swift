import Foundation

/// Los colores de la app, en `0xRRGGBB`, y cuánto destaca uno sobre otro.
///
/// Un gris cálido con el verde alfalfa, los mismos que en el iPhone. `Theme` los pinta. Están aquí para poder medirlos
/// (`PaletteTests`): un verde que destaca como dibujo puede dejar sin leer el texto que lleva encima.
public enum Palette {

    // MARK: - Superficies

    /// El mismo en las tres columnas: las separa una línea, no un tono.
    public static let background: UInt32 = 0x262624
    public static let card: UInt32 = 0x2D2D2A
    /// Código y campos: se distinguen del fondo y también dentro de una tarjeta.
    public static let field: UInt32 = 0x1F1F1D
    /// El cuadro de escribir y la bandeja de opciones que lleva debajo.
    public static let composer: UInt32 = 0x31312E
    public static let tray: UInt32 = 0x2A2A28
    /// La fila elegida, en verde; los botones neutros van en `control`.
    public static let selection: UInt32 = 0x283F2D
    public static let control: UInt32 = 0x3A3A36
    public static let bubble: UInt32 = 0x3A3A36
    /// El verde muy oscuro de la carpeta elegida y del recuadro de la hoja.
    public static let alfalfaTint: UInt32 = 0x2A352B
    /// Las líneas añadidas y quitadas de un diff.
    public static let added: UInt32 = 0x233A28
    public static let removed: UInt32 = 0x45302D

    /// Todo lo que puede llevar texto de cualquier color encima.
    public static let surfaces = [background, card, field, composer, tray, selection, control, bubble, alfalfaTint,
                                  added, removed]

    // MARK: - Etiquetas

    /// Las de «Interrumpida» y «Fallida» y el número de lo pendiente. Encima sólo va el blanco del texto.
    public static let warningTint: UInt32 = 0x5C4E2F
    public static let dangerTint: UInt32 = 0x5E3A36
    public static let counter: UInt32 = 0x41513F
    public static let tags = [warningTint, dangerTint, counter]

    // MARK: - Líneas

    public static let border: UInt32 = 0x383835
    public static let cardBorder: UInt32 = 0x45443F
    /// Un interruptor apagado.
    public static let switchOff: UInt32 = 0x56554F

    // MARK: - Texto

    public static let text: UInt32 = 0xE8E6E1
    public static let secondary: UInt32 = 0xBBB9B3
    public static let muted: UInt32 = 0xA5A39D
    public static let alfalfa: UInt32 = 0x6FBF73
    public static let alfalfaLight: UInt32 = 0x8FD08F
    public static let warning: UInt32 = 0xE5B23E
    public static let danger: UInt32 = 0xE88A80
    public static let link: UInt32 = 0x8FB4F5

    /// Los que se usan para escribir sobre cualquiera de las superficies.
    public static let texts = [text, secondary, muted, alfalfa, alfalfaLight, warning, danger, link]

    // MARK: - Botones y puntos

    /// El botón principal y lo que se escribe sobre él y sobre el verde.
    public static let light: UInt32 = 0xF2F0EB
    public static let dark: UInt32 = 0x1C1C1A
    /// El punto de lo que ha ido bien: una sesión terminada, Ollama conectado.
    public static let done: UInt32 = 0x6FBF73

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
