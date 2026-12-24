import XCTest

@testable import AlfalfaKit

final class ComposerActionTests: XCTestCase {

    // MARK: - Pruebas

    func testConAlgoEscritoElBotonEnviaAunqueElAgenteTrabaje() {
        let action = ComposerAction(text: "Usa también el tema oscuro", attachments: 0, running: true)
        XCTAssertEqual(action.main, .send)
        XCTAssertTrue(action.hasDraft)
        XCTAssertTrue(action.offersStop, "Detener tiene que seguir a mano mientras se escribe")
    }

    func testUnaImagenSinTextoTambienSeEnvia() {
        let action = ComposerAction(text: "", attachments: 1, running: true)
        XCTAssertEqual(action.main, .send)
        XCTAssertTrue(action.offersStop)
    }

    func testConElCuadroVacioDetiene() {
        for text in ["", "  ", "\n \t"] {
            let action = ComposerAction(text: text, attachments: 0, running: true)
            XCTAssertEqual(action.main, .stop, "con \(text.debugDescription)")
            XCTAssertFalse(action.offersStop, "ya lo hace el botón redondo")
        }
    }

    func testSinTurnoEnMarchaSoloEnvia() {
        let empty = ComposerAction(text: "", attachments: 0, running: false)
        XCTAssertEqual(empty.main, .send)
        XCTAssertFalse(empty.hasDraft, "vacío, el botón se ve apagado")
        XCTAssertFalse(empty.offersStop)
        XCTAssertFalse(ComposerAction(text: "Hola", attachments: 0, running: false).offersStop)
    }
}
