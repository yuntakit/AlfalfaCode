import XCTest
@testable import AlfalfaKit

final class WaitingNoticeTests: XCTestCase {
    func testTellsOncePerWaitAndOnlyIfItLasts() {
        var notices = WaitingNotices()
        XCTAssertEqual(notices.due(["a": 100], now: 110), [])
        XCTAssertEqual(notices.due(["a": 100], now: 221), ["a"])
        XCTAssertEqual(notices.due(["a": 100], now: 400), [])
        // Contestada y otra nueva: vuelve a contar desde su principio.
        XCTAssertEqual(notices.due(["a": 390], now: 400), [])
        XCTAssertEqual(notices.due(["a": 390], now: 511), ["a"])
        XCTAssertEqual(notices.due([:], now: 600), [])
        // Sin hora propia (una sesión de esta app), desde que se ve.
        XCTAssertEqual(notices.due(["b": Double?.none], now: 1000), [])
        XCTAssertEqual(notices.due(["b": Double?.none], now: 1121), ["b"])
    }

    func testTheSessionListSaysWhatItWaitsFor() {
        let line = #"{"version":2,"tipo":"sesiones","sesiones":[{"id":"s","estado":"running","encargo":"x","#
            + #""cwd":"/tmp","te_espera":{"desde":10.5,"proposito":"Compilar","motivo":"salir_sandbox","cuantas":2}}]}"#
        guard case let .sessions(rows)? = AlfalfaMessage.decode(line: line), let row = rows.first else {
            return XCTFail("no es sesiones")
        }
        XCTAssertTrue(row.isRunningElsewhere)
        XCTAssertEqual(row.waiting, SessionWait(since: 10.5, purpose: "Compilar", count: 2))
        XCTAssertEqual(row.waiting?.text, "Te espera: Compilar (y 1 más)")
    }
}
