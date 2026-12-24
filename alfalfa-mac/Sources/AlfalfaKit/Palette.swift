import Foundation

/// Los colores de la app, en `0xRRGGBB`, y cuánto destaca uno sobre otro.
///
/// `Theme` los pinta. Están aquí para poder medirlos (`PaletteTests`): un verde que destaca como dibujo puede dejar sin
/// leer el texto que lleva encima.
public enum Palette {

    // MARK: - Superficies

    /// El mismo en las tres columnas: las separa una línea, no un tono.
    public static let background: UInt32 = 0x0F1112
    public static let card: UInt32 = 0x191B1D
    /// Código y campos: se distinguen del fondo y también dentro de una tarjeta.
    public static let field: UInt32 = 0x141618
    /// El cuadro de escribir y la bandeja de opciones que lleva debajo.
    public static let composer: UInt32 = 0x1E1F23
    public static let tray: UInt32 = 0x151718
    /// La fila elegida, en verde; los botones neutros van en `control`.
    public static let selection: UInt32 = 0x1D3930
    public static let control: UInt32 = 0x2C2F33
    public static let bubble: UInt32 = 0x282A2E
    /// El verde muy oscuro de la carpeta elegida y del recuadro de la hoja.
    public static let alfalfaTint: UInt32 = 0x162821
    /// Las líneas añadidas y quitadas de un diff.
    public static let added: UInt32 = 0x11271D
    public static let removed: UInt32 = 0x382424

    /// Todo lo que puede llevar texto de cualquier color encima.
    public static let surfaces = [background, card, field, composer, tray, selection, control, bubble, alfalfaTint,
                                  added, removed]

    // MARK: - Etiquetas

    /// Las de «Interrumpida» y «Fallida» y el número de lo pendiente. Encima sólo va el blanco del texto.
    public static let warningTint: UInt32 = 0x524833
    public static let dangerTint: UInt32 = 0x523231
    public static let counter: UInt32 = 0x3C4B46
    public static let tags = [warningTint, dangerTint, counter]

    // MARK: - Líneas

    public static let border: UInt32 = 0x26282A
    public static let cardBorder: UInt32 = 0x34373A
    /// Un interruptor apagado.
    public static let switchOff: UInt32 = 0x45494E

    // MARK: - Texto

    public static let text: UInt32 = 0xF5F6F7
    public static let secondary: UInt32 = 0xC6C8CC
    public static let muted: UInt32 = 0xA3A6AB
    public static let alfalfa: UInt32 = 0x66C596
    public static let alfalfaLight: UInt32 = 0x78D3A3
    public static let warning: UInt32 = 0xF3C751
    public static let danger: UInt32 = 0xF3787C
    public static let link: UInt32 = 0x7BA7F0

    /// Los que se usan para escribir sobre cualquiera de las superficies.
    public static let texts = [text, secondary, muted, alfalfa, alfalfaLight, warning, danger, link]

    // MARK: - Botones y puntos

    /// El botón principal y lo que se escribe sobre él y sobre el verde.
    public static let light: UInt32 = 0xF2F2F2
    public static let dark: UInt32 = 0x0F1112
    /// El punto de lo que ha ido bien: una sesión terminada, Ollama conectado.
    public static let done: UInt32 = 0x53C471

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
