import AlfalfaKit
import XCTest

/// Qué filas de la barra lateral escriben su estado y en cuáles basta el punto de color.
final class SessionToneTests: XCTestCase {
    func testTheDotIsEnoughWhenNothingNeedsYou() {
        let written = SessionTone.allCases.filter { $0.needsText(withoutColor: false, reduceMotion: false) }
        XCTAssertEqual(written, [.attention, .problem])
    }

    func testWithoutMotionAWorkingSessionSaysSo() {
        let written = SessionTone.allCases.filter { $0.needsText(withoutColor: false, reduceMotion: true) }
        XCTAssertEqual(written, [.working, .attention, .problem])
    }

    func testWithoutColorsEveryRowSaysItsState() {
        XCTAssertTrue(SessionTone.allCases.allSatisfy { $0.needsText(withoutColor: true, reduceMotion: false) })
    }
}
