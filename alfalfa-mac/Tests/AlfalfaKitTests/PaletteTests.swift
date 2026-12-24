@testable import AlfalfaKit
import XCTest

/// El texto se lee sobre todos los colores de la app: 4,5:1 o más, lo que piden las WCAG.
final class PaletteTests: XCTestCase {

    func testContrastIsTheOneOfTheWCAG() {
        XCTAssertEqual(Palette.contrast(0xFFFFFF, 0x000000), 21, accuracy: 0.01)
        XCTAssertEqual(Palette.contrast(0x777777, 0xFFFFFF), 4.48, accuracy: 0.01)
        XCTAssertEqual(Palette.contrast(0x131313, 0x131313), 1, accuracy: 0.01)
    }

    func testEveryTextReadsOnEverySurface() {
        for surface in Palette.surfaces {
            for text in Palette.texts {
                XCTAssertGreaterThanOrEqual(Palette.contrast(text, surface), 4.5,
                                            String(format: "%06X sobre %06X", text, surface))
            }
        }
    }

    func testTheTagsReadInWhite() {
        for tag in Palette.tags {
            XCTAssertGreaterThanOrEqual(Palette.contrast(Palette.text, tag), 4.5, String(format: "%06X", tag))
        }
    }

    /// Sobre el verde el texto blanco no se lee (2,1:1): va siempre en oscuro.
    func testTheTextOnFilledButtonsIsDark() {
        for fill in [Palette.alfalfa, Palette.alfalfaLight, Palette.light, Palette.done] {
            XCTAssertGreaterThanOrEqual(Palette.contrast(Palette.dark, fill), 4.5, String(format: "%06X", fill))
        }
        XCTAssertLessThan(Palette.contrast(Palette.text, Palette.alfalfa), 3)
    }

    /// El punto de color es lo único que dice el estado: también tiene que verse en la fila elegida.
    func testTheStateDotsStandOut() {
        for dot in [Palette.done, Palette.alfalfa, Palette.warning, Palette.danger, Palette.muted] {
            for surface in [Palette.background, Palette.selection] {
                XCTAssertGreaterThanOrEqual(Palette.contrast(dot, surface), 3, String(format: "%06X", dot))
            }
        }
    }
}
