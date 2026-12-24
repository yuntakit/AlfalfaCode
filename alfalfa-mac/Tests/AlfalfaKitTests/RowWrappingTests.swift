import XCTest
@testable import AlfalfaKit

/// Los botones que no caben bajan enteros a otra línea.
final class RowWrappingTests: XCTestCase {

    func testAllInOneLineWhenTheyFit() {
        XCTAssertEqual(RowWrapping.rows(widths: [120, 170, 70, 110], available: 500, spacing: 10), [0..<4])
        XCTAssertEqual(RowWrapping.rows(widths: [120, 170, 70, 110], available: .infinity, spacing: 10), [0..<4])
    }

    func testWhatDoesNotFitGoesToTheNextLine() {
        XCTAssertEqual(RowWrapping.rows(widths: [120, 170, 70, 110], available: 422, spacing: 10), [0..<3, 3..<4])
        XCTAssertEqual(RowWrapping.rows(widths: [120, 290, 70, 110], available: 422, spacing: 10), [0..<2, 2..<4])
    }

    func testOneWiderThanTheLineGoesAlone() {
        XCTAssertEqual(RowWrapping.rows(widths: [50, 500, 50], available: 300, spacing: 10), [0..<1, 1..<2, 2..<3])
        XCTAssertEqual(RowWrapping.rows(widths: [500], available: 300, spacing: 10), [0..<1])
    }

    /// Al colocarlos se vuelve a repartir con el ancho ya medido: tiene que salir lo mismo.
    func testMeasuringAndPlacingAgree() {
        let widths: [Double] = [120.3, 170.7, 70.2, 110.9]
        XCTAssertEqual(RowWrapping.rows(widths: widths, available: 422, spacing: 10), [0..<3, 3..<4])
        // La primera línea mide 381,2 y SwiftUI puede darle 381.
        XCTAssertEqual(RowWrapping.rows(widths: widths, available: 381, spacing: 10), [0..<3, 3..<4])
    }

    /// El pie de la sesión: todos los avisos con su texto, uno sin él, todos sin él o sólo el estado.
    func testTheFullestVersionThatFits() {
        let versions: [Double] = [420, 340, 180, 90]
        XCTAssertEqual(RowWrapping.firstFitting(versions, in: .infinity), 0)
        XCTAssertEqual(RowWrapping.firstFitting(versions, in: 420), 0)
        XCTAssertEqual(RowWrapping.firstFitting(versions, in: 419), 1)
        XCTAssertEqual(RowWrapping.firstFitting(versions, in: 200), 2)
        XCTAssertEqual(RowWrapping.firstFitting(versions, in: 100), 3)
        XCTAssertEqual(RowWrapping.firstFitting(versions, in: 10), 3)
        XCTAssertEqual(RowWrapping.firstFitting([], in: 10), 0)
    }

    /// Las opciones de debajo del cuadro de escribir: con sitio se separan y sin él se juntan antes de bajar.
    func testTheGapOpensWithRoomAndClosesWithoutIt() {
        let widths: [Double] = [100, 200, 60]
        XCTAssertEqual(RowWrapping.spacing(between: widths, available: 800, from: 8, upTo: 30), 30)
        XCTAssertEqual(RowWrapping.spacing(between: widths, available: 400, from: 8, upTo: 30), 20)
        XCTAssertEqual(RowWrapping.spacing(between: widths, available: 370, from: 8, upTo: 30), 8)
        XCTAssertEqual(RowWrapping.spacing(between: widths, available: .infinity, from: 8, upTo: 30), 30)
        XCTAssertEqual(RowWrapping.spacing(between: [100], available: 800, from: 8, upTo: 30), 8)
    }

    func testNothing() {
        XCTAssertEqual(RowWrapping.rows(widths: [], available: 300, spacing: 10), [])
        XCTAssertEqual(RowWrapping.spacing(between: [], available: 300, from: 8, upTo: 30), 8)
    }
}
