@testable import AlfalfaKit
import XCTest

/// Las tarjetas del canvas no se pisan, sus flechas van por los huecos y la miga de pan enseña lo que cabe.
final class PathLayoutTests: XCTestCase {

    // MARK: - Tarjetas

    func testTheCardsGoInRowsAndANewPlanStartsOne() {
        let path = path(4) { work in
            work.compact()
            work.plan("[>] Grabar", "[ ] Medir")
        }
        let layout = PathLayout(path, width: 1_040)
        // Cuatro pasos, el del plan nuevo y el que le queda: tres por fila, y el plan nuevo no sigue en la suya.
        XCTAssertEqual(layout.frames.map(\.minX), [28, 368, 708, 28, 28, 368])
        XCTAssertEqual(Set(layout.frames.map(\.minY)).count, 3)
        XCTAssertEqual(layout.labels.map(\.text), ["Plan nuevo: se compactó el contexto"])
        for (index, frame) in layout.frames.enumerated() {
            XCTAssertTrue(CGRect(origin: .zero, size: layout.size).contains(frame))
            for other in layout.frames[..<index] { XCTAssertFalse(frame.intersects(other)) }
        }
    }

    func testANarrowWindowKeepsOneColumn() {
        let layout = PathLayout(path(3), width: 200)
        XCTAssertEqual(Set(layout.frames.map(\.minX)), [28])
        XCTAssertEqual(layout.arrows.map(\.points.count), [2, 2], "una debajo de otra, la flecha es recta")
        XCTAssertGreaterThanOrEqual(layout.size.width, PathLayout.card.width)
    }

    func testTheWholePathFitsAsBigAsItCan() {
        let path = path(9), area = CGSize(width: 820, height: 640)
        XCTAssertGreaterThan(PathLayout(path, width: area.width).size.height, area.height, "en dos columnas no cabe")
        let best = PathLayout.fitting(path, in: area)
        let layout = PathLayout(path, width: best.width ?? area.width)
        XCTAssertEqual(layout.columns, 3)
        XCTAssertLessThanOrEqual(layout.size.width * best.zoom, area.width + 0.01)
        XCTAssertLessThanOrEqual(layout.size.height * best.zoom, area.height + 0.01)
        XCTAssertGreaterThan(best.zoom, 0.75)
        // Lo que ya cabe se queda como está.
        let small = PathLayout.fitting(self.path(2), in: area)
        XCTAssertEqual(small.zoom, 1)
        XCTAssertNil(small.width)
    }

    /// Al abrirse el panel queda menos ancho, y elegir una tarjeta no tiene que cambiarlas de sitio.
    func testTheCardsStayInTheirRowsIfThePathLooksAlmostTheSame() {
        let path = path(5), area = CGSize(width: 820, height: 600)
        let best = PathLayout.fitting(path, in: area), kept = PathLayout.fitting(path, in: area, keeping: 3)
        XCTAssertEqual(PathLayout(path, width: best.width ?? area.width).columns, 2)
        XCTAssertEqual(PathLayout(path, width: kept.width ?? area.width).columns, 3)
        XCTAssertGreaterThan(kept.zoom, best.zoom * 0.9)
        // Si de otra manera se ve bastante más grande, sí.
        let narrow = CGSize(width: 420, height: 600)
        XCTAssertLessThan(PathLayout(path, width: PathLayout.fitting(path, in: narrow, keeping: 3).width ?? narrow.width).columns, 3)
    }

    // MARK: - Flechas

    func testEveryArrowEndsAtItsCardWithoutCrossingAnother() {
        let path = path(9) { work in
            work.edit("a.py", from: "a1", to: "a2")
        } before: { index, work in
            if index == 0 || index == 5 { work.edit("a.py", from: "a\(index)", to: "a\(index)b") }
            if index == 1 || index == 3 { work.edit("b.py", from: "b\(index)", to: "b\(index)b") }
        }
        XCTAssertEqual(path.returns.map { [$0.from, $0.to] }, [[3, 1], [5, 0], [8, 5]])
        for width in stride(from: CGFloat(300), through: 1_800, by: 150) {
            let layout = PathLayout(path, width: width)
            XCTAssertEqual(layout.arrows.filter(\.isReturn).count, 3)
            for arrow in layout.arrows {
                let start = layout.frames[arrow.from], end = layout.frames[arrow.to]
                XCTAssertTrue(start.insetBy(dx: -1, dy: -1).contains(arrow.points[0]))
                XCTAssertTrue(end.insetBy(dx: -8, dy: -8).contains(arrow.points[arrow.points.count - 1]))
                for (one, other) in zip(arrow.points, arrow.points.dropFirst()) {
                    XCTAssertTrue(one.x == other.x || one.y == other.y, "sólo tramos rectos")
                    let line = CGRect(x: min(one.x, other.x), y: min(one.y, other.y), width: abs(one.x - other.x),
                                      height: abs(one.y - other.y))
                    for frame in layout.frames { XCTAssertFalse(line.intersects(frame.insetBy(dx: 1, dy: 1)), "ancho \(width)") }
                }
            }
            // La que vuelve no sale por donde entra la del paso anterior.
            for back in layout.arrows.filter(\.isReturn) {
                let entry = layout.arrows.first { !$0.isReturn && $0.to == back.from }?.points.last
                XCTAssertFalse(entry?.x == back.points[0].x && (entry?.y ?? 0) < back.points[0].y, "ancho \(width)")
            }
        }
    }

    func testAReturnInTheFirstRowHasRoomAbove() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar", "[ ] Probar")
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar")
        work.plan("[x] Leer", "[x] Arreglar", "[>] Probar")
        XCTAssertEqual(PathLayout(work.path, width: 1_040).frames[0].minY, 30)
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar")
        let layout = PathLayout(work.path, width: 1_040)
        let height = layout.arrows.first(where: \.isReturn)?.points.map(\.y).min() ?? 0
        XCTAssertGreaterThan(height, 20)
        XCTAssertEqual(layout.labels.map(\.text), ["lo retomó"])
    }

    func testTooManyReturnsOnlyShowTheOnesOfTheChosenStep() {
        let path = path(12, each: { index, work in work.edit("f\(index % 2).py", from: "\(index)", to: "\(index)b") })
        XCTAssertGreaterThan(path.returns.count, PathLayout.maxReturns)
        let layout = PathLayout(path, width: 1_040)
        XCTAssertTrue(layout.hidesReturns)
        XCTAssertFalse(layout.arrows.contains(where: \.isReturn))
        let chosen = PathLayout(path, width: 1_040, selected: 5)
        XCTAssertEqual(chosen.arrows.filter(\.isReturn).map(\.from), [5])
        XCTAssertEqual(chosen.frames, layout.frames, "elegir un paso no mueve las tarjetas")
    }

    func testAnAddedStepIsMarkedOnItsArrow() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Probar")
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar")
        let layout = PathLayout(work.path, width: 1_040)
        XCTAssertEqual(layout.additions, [CGPoint(x: layout.frames[0].maxX + 12, y: layout.frames[0].midY)])
        XCTAssertEqual(layout.arrows.map(\.isPending), [false, true])
    }

    // MARK: - Miga de pan

    func testTheStripShowsEverythingThatFits() {
        XCTAssertEqual(PathStrip.fit([100, 100, 100], more: 90, separator: 20, in: 340), [.step(0), .step(1), .step(2)])
        XCTAssertEqual(PathStrip.fit([], more: 90, separator: 20, in: 340), [])
    }

    func testTheStripKeepsTheEndsAndTheChosenOne() {
        let widths = [CGFloat](repeating: 100, count: 9)
        XCTAssertEqual(PathStrip.fit(widths, more: 90, separator: 20, in: 480),
                       [.step(0), .more([1, 2, 3, 4, 5, 6]), .step(7), .step(8)])
        XCTAssertEqual(PathStrip.fit(widths, more: 90, separator: 20, in: 600, keeping: 4),
                       [.more([0, 1, 2, 3]), .step(4), .more([5, 6]), .step(7), .step(8)])
        // Aunque no quepa nada más, se ve dónde está.
        XCTAssertEqual(PathStrip.fit(widths, more: 90, separator: 20, in: 50), [.more(Array(0...7)), .step(8)])
        for width in stride(from: CGFloat(320), through: 1_100, by: 60) {
            let parts = PathStrip.fit(widths, more: 90, separator: 20, in: width)
            let shown = parts.reduce(CGFloat(parts.count - 1) * 20) { if case .step = $1 { return $0 + 100 } else { return $0 + 90 } }
            XCTAssertLessThanOrEqual(shown, width)
        }
    }

    // MARK: - Métodos privados

    /// Un recorrido de `count` pasos, uno detrás de otro. `before`: lo que hace en cada uno menos en el último.
    private func path(_ count: Int, _ last: (inout RecordedWork) -> Void = { _ in },
                      before each: (Int, inout RecordedWork) -> Void = { _, _ in }) -> SessionPath {
        path(count, each: { index, work in if index < count - 1 { each(index, &work) } else { last(&work) } })
    }

    private func path(_ count: Int, each: (Int, inout RecordedWork) -> Void) -> SessionPath {
        var work = RecordedWork()
        for current in 0..<count {
            work.plan((0..<count).map { "[\($0 < current ? "x" : $0 == current ? ">" : " ")] Paso número \($0)" })
            each(current, &work)
        }
        return work.path
    }
}
