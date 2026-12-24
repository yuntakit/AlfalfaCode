@testable import AlfalfaKit
import XCTest

final class SessionTagTests: XCTestCase {

    func testTheTagIsTheNameOfTheState() {
        XCTAssertEqual(SessionTag.text("Interrumpida · se puede reanudar"), "Interrumpida")
        XCTAssertEqual(SessionTag.text("fallida"), "Fallida")
        XCTAssertEqual(SessionTag.text("te espera"), "Te espera")
        XCTAssertEqual(SessionTag.text(""), "")
    }
}
