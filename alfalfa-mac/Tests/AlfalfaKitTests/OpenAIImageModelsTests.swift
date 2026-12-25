@testable import AlfalfaKit
import XCTest

/// Ajustes ▸ Proveedores ▸ Generación de imágenes: qué enseña el selector del modelo de la API y qué le dice al motor.
final class OpenAIImageModelsTests: XCTestCase {
    private let known = ["gpt-image-2.6-flare", "gpt-image-2.6-sunburst"]

    func testTheFirstOneIsTheDefaultAndFollowsTheEngine() throws {
        let models = try XCTUnwrap(OpenAIImageModels(known: known))
        XCTAssertEqual(models.current, "gpt-image-2.6-flare")
        XCTAssertEqual(models.options, known)
        // Con «-» no queda fijado: si otra versión cambia el predeterminado, se usa el nuevo.
        XCTAssertEqual(models.argument(for: "gpt-image-2.6-flare"), "-")
        XCTAssertEqual(models.argument(for: "gpt-image-2.6-sunburst"), "gpt-image-2.6-sunburst")
    }

    func testOneTypedByHandIsAlsoInTheList() throws {
        let typed = try XCTUnwrap(OpenAIImageModels(known: known, chosen: "gpt-image-3"))
        XCTAssertEqual(typed.current, "gpt-image-3")
        XCTAssertEqual(typed.options, known + ["gpt-image-3"])
        XCTAssertEqual(try XCTUnwrap(OpenAIImageModels(known: known, chosen: known[1])).options, known)
    }

    func testOnlyAcceptsWhatTheEngineAccepts() {
        for name in ["gpt-image-3", "gpt-image-2.5-flare-2026-09-08", "a", String(repeating: "x", count: 120)] {
            XCTAssertTrue(OpenAIImageModels.isValid(name), name)
        }
        let long = String(repeating: "x", count: 121)
        for name in ["", "-", "con espacios", "../fuera", "gpt\nimage", "gpt-image-3\n", long] {
            XCTAssertFalse(OpenAIImageModels.isValid(name), name)
        }
    }
}
