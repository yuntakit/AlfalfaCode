@testable import AlfalfaKit
import XCTest

final class SidebarOrderTests: XCTestCase {
    func testGoesToTheNextAndThePreviousOne() {
        let all = [true, true, true]
        XCTAssertEqual(SidebarOrder.neighbor(of: 0, step: 1, visible: all), 1)
        XCTAssertEqual(SidebarOrder.neighbor(of: 2, step: -1, visible: all), 1)
    }

    func testStopsAtTheEnds() {
        let all = [true, true]
        XCTAssertNil(SidebarOrder.neighbor(of: 1, step: 1, visible: all))
        XCTAssertNil(SidebarOrder.neighbor(of: 0, step: -1, visible: all))
        XCTAssertNil(SidebarOrder.neighbor(of: nil, step: 1, visible: []))
    }

    func testFromNewTaskItGoesDownToTheFirstOne() {
        XCTAssertEqual(SidebarOrder.neighbor(of: nil, step: 1, visible: [true, true]), 0)
        XCTAssertEqual(SidebarOrder.neighbor(of: nil, step: 1, visible: [false, true]), 1)
        XCTAssertNil(SidebarOrder.neighbor(of: nil, step: -1, visible: [true, true]), "encima no hay sesiones")
    }

    func testSkipsTheOnesInACollapsedFolder() {
        let rows = [true, false, false, true]
        XCTAssertEqual(SidebarOrder.neighbor(of: 0, step: 1, visible: rows), 3)
        XCTAssertEqual(SidebarOrder.neighbor(of: 3, step: -1, visible: rows), 0)
        // La abierta está dentro de una carpeta plegada: se sigue desde su sitio.
        XCTAssertEqual(SidebarOrder.neighbor(of: 1, step: 1, visible: rows), 3)
        XCTAssertEqual(SidebarOrder.neighbor(of: 2, step: -1, visible: rows), 0)
    }
}
