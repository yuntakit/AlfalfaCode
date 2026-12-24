@testable import AlfalfaKit
import XCTest

final class SessionHintTests: XCTestCase {

    // MARK: - Propiedades privadas

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Lima") ?? .current
        return calendar
    }

    /// 24 de diciembre de 2026, 11:00 en Lima.
    private let now = Date(timeIntervalSince1970: 1_798_128_000)

    // MARK: - Pruebas

    func testTheWholeTitleThenTheStateAndWhen() {
        let text = SessionHint.text(title: "Arregla el carrito\ncuando se quita el último producto",
                                    status: "completada", last: now.addingTimeInterval(-7_300), now: now,
                                    calendar: calendar)
        XCTAssertEqual(text, "Arregla el carrito cuando se quita el último producto\nCompletada · hace 2 horas")
        XCTAssertEqual(SessionHint.text(title: "Uno", status: "trabajando", last: nil), "Uno\nTrabajando")
    }

    func testAVeryLongTaskIsCut() {
        let text = SessionHint.text(title: String(repeating: "a", count: 20_000), status: "lista", last: nil)
        XCTAssertLessThan(text.count, 420)
        XCTAssertTrue(text.hasSuffix("\nLista"))
    }

    func testHowLongAgo() {
        func ago(_ seconds: Double) -> String {
            SessionHint.ago(now.addingTimeInterval(-seconds), now: now, calendar: calendar)
        }
        XCTAssertEqual(ago(5), "hace un momento")
        XCTAssertEqual(ago(60), "hace 1 minuto")
        XCTAssertEqual(ago(59 * 60), "hace 59 minutos")
        XCTAssertEqual(ago(3_600), "hace 1 hora")
        XCTAssertEqual(ago(10 * 3_600), "hace 10 horas")
        // A las 23:00 de la víspera: doce horas, pero otro día.
        XCTAssertEqual(ago(12 * 3_600), "ayer")
        XCTAssertEqual(ago(4 * 86_400), "hace 4 días")
        XCTAssertEqual(ago(12 * 86_400), "el 12 de diciembre")
        XCTAssertEqual(ago(400 * 86_400), "el 19 de noviembre de 2025")
        XCTAssertEqual(ago(-30), "hace un momento", "un reloj algo adelantado no da horas negativas")
    }
}

final class SimilarTitlesTests: XCTestCase {
    private let quita = "Arregla el carrito cuando se quita el último producto"
    private let cupon = "Arregla el carrito cuando el cupón ya caducó"

    /// Los títulos, por su número de fila, que se cortan por el medio.
    private func cut(_ titles: [String], fitting: Int = 35) -> [String] {
        let rows = titles.enumerated().map { (id: "\($0)", title: $1) }
        return SimilarTitles.needingEnding(rows, fitting: fitting).sorted()
    }

    func testTitlesThatStartTheSameShowHowTheyEnd() {
        let others = ["Arregla el carrito en el móvil", "Añade el filtro por talla en la lista de productos"]
        XCTAssertEqual(cut([quita, cupon] + others), ["0", "1"])
    }

    func testAWideSidebarAlreadyShowsTheDifference() {
        XCTAssertEqual(cut([quita, cupon], fitting: 50), [])
    }

    func testAShortTwinDoesNotNeedIt() {
        XCTAssertEqual(cut(["Arregla el carrito cuando", quita]), ["1"])
    }

    func testIfTheyAlsoEndTheSameItDoesNotHelp() {
        let one = "Revisa el módulo de los pagos con tarjeta y pasa las pruebas"
        let two = "Revisa el módulo de los pagos con saldo y pasa las pruebas"
        XCTAssertEqual(cut([one, two]), [])
    }

    func testRepeatedTitlesAreNotTwins() {
        XCTAssertEqual(cut([quita, quita]), [])
    }

    func testMoreLettersFitInAWiderSidebar() {
        XCTAssertEqual(SimilarTitles.fitting(sidebarWidth: ColumnWidth.sidebar.standard), 35)
        XCTAssertGreaterThan(SimilarTitles.fitting(sidebarWidth: ColumnWidth.sidebar.maximum), 45)
        XCTAssertGreaterThanOrEqual(SimilarTitles.fitting(sidebarWidth: 10), 12)
    }
}
