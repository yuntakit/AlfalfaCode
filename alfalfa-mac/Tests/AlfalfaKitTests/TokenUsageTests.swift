import XCTest
@testable import AlfalfaKit

final class TokenUsageTests: XCTestCase {
    func testTheUsageEventCarriesTheBreakdown() throws {
        let line = #"{"version":2,"tipo":"uso_sesion","tokens":1050,"tokens_desglose":{"entrada_nueva":400,"#
            + #""cache_leidos":600,"salida":50,"sin_medir":["cache_escritos"]},"#
            + #""equivalente_api":{"usd":1.5,"es_minimo":true}}"#
        guard case let .sessionUsage(tokens, cost, usage)? = AlfalfaMessage.decode(line: line) else {
            return XCTFail("no es uso_sesion")
        }
        XCTAssertEqual(tokens, 1050)
        XCTAssertNil(cost)
        // Sin el dato de la caché escrita no se enseña un cero.
        XCTAssertNil(usage?.cacheWritten)
        XCTAssertEqual(usage?.text, "400 nuevos · 600 leídos de caché · caché escrita sin dato · 50 de salida")
        XCTAssertTrue(usage?.equivalentText?.hasPrefix("al menos ") ?? false)
    }

    func testAnOlderEngineSendsNoBreakdown() {
        XCTAssertNil(TokenUsage(breakdown: nil, equivalent: nil))
    }
}
