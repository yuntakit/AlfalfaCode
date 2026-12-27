@testable import AlfalfaKit
import XCTest

final class CodexImageModelsTests: XCTestCase {
    private let fields = #","modelos_codex_imagen":[{"modelo":"gpt-6.3-astra","nombre":"GPT-6.3-Astra","# +
        #""esfuerzos":["low","ultra"]},{"modelo":"gpt-6-luna","nombre":"GPT-6-Luna","esfuerzos":["low"]}],"# +
        #""codex_por_defecto":{"modelo":"gpt-6.3-astra","esfuerzo":"low"}"#

    private func decode(_ fields: String) -> CodexImageModels? {
        let line = #"{"version":2,"tipo":"proveedor_imagen","proveedor":"codex""# + fields + "}"
        guard case let .imageProvider(_, _, _, _, _, _, codex)? = AlfalfaMessage.decode(line: line) else { return nil }
        return codex
    }

    func testDecodesTheModelsAndTheDefault() throws {
        let codex = try XCTUnwrap(decode(fields))
        XCTAssertEqual(codex.models.map(\.name), ["GPT-6.3-Astra", "GPT-6-Luna"])
        XCTAssertEqual(codex.defaultModel, "gpt-6.3-astra")
        XCTAssertEqual(codex.defaultEffort, "low")
        XCTAssertNil(decode(""))
        XCTAssertNil(decode(#","modelos_codex_imagen":[]"#))
    }

    func testEachModelOffersOnlyItsEfforts() throws {
        let codex = try XCTUnwrap(decode(fields))
        XCTAssertEqual(codex.efforts(for: ""), ["low", "ultra"])
        XCTAssertEqual(codex.efforts(for: "gpt-6-luna"), ["low"])
        XCTAssertEqual(codex.efforts(for: "gpt-9"), [])
        XCTAssertEqual(codex.effort("low", movingTo: "gpt-6-luna"), "low")
        XCTAssertEqual(codex.effort("ultra", movingTo: "gpt-6-luna"), "")
    }

    func testKeepsASavedModelThatCodexNoLongerOffers() throws {
        let codex = try XCTUnwrap(decode(fields))
        XCTAssertEqual(codex.options(chosen: ""), codex.models)
        XCTAssertEqual(codex.options(chosen: "gpt-6-luna"), codex.models)
        XCTAssertEqual(codex.options(chosen: "gpt-9").last?.id, "gpt-9")
    }
}
