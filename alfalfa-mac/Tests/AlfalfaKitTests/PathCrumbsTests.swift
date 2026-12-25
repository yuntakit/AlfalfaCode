@testable import AlfalfaKit
import XCTest

/// Lo que enseñan la miga de pan y las tarjetas: cómo está cada paso, a dónde lleva y lo que se lee en él.
final class PathCrumbsTests: XCTestCase {

    // MARK: - Estado

    func testWithNobodyWorkingTheCurrentStepIsHalfDone() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar", "[ ] Probar")
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar")
        XCTAssertEqual(PathCrumbs(work.path, isWorking: true).crumbs.map(\.state), [.done, .current])
        XCTAssertEqual(PathCrumbs(work.path, isWorking: false).crumbs.map(\.state), [.done, .halfDone])
        XCTAssertEqual(PathCrumbs(work.path, isWorking: true).pending, ["Probar"])
    }

    func testItSaysWhatItWentBackToOnlyWhileItIsThere() {
        var work = RecordedWork()
        work.plan("[>] Motor", "[ ] Menú", "[ ] Sonido", "[ ] Remate")
        work.edit("motor.py", from: "a1", to: "a2")
        work.plan("[x] Motor", "[>] Menú", "[ ] Sonido", "[ ] Remate")
        work.plan("[x] Motor", "[x] Menú", "[>] Sonido", "[ ] Remate")
        XCTAssertNil(PathCrumbs(work.path, isWorking: true).returned)
        work.edit("motor.py", from: "a2", to: "a3")
        XCTAssertEqual(PathCrumbs(work.path, isWorking: true).returned, "volvió a motor.py")
        work.plan("[x] Motor", "[x] Menú", "[x] Sonido", "[>] Remate")
        XCTAssertNil(PathCrumbs(work.path, isWorking: true).returned)
    }

    /// El recorrido cambia con cada cosa que hace el agente; la barra sólo se repinta si cambia lo que enseña.
    func testWorkingInAStepDoesNotRepaintTheBar() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar")
        let path = work.path, crumbs = PathCrumbs(path, isWorking: true)
        work.call("read_file", target: "a.py", lasting: 3)
        work.agent("La suma está en a.py.")
        XCTAssertNotEqual(work.path, path)
        XCTAssertEqual(PathCrumbs(work.path, isWorking: true), crumbs)
    }

    // MARK: - Su sitio

    func testAStepDoneAlongWithAnotherLeadsToTheNextOne() {
        var work = RecordedWork()
        work.user("Arregla la suma")
        work.plan("[>] Leer", "[ ] Apuntar los fallos", "[ ] Arreglar")
        work.call("read_file", target: "a.py")
        work.plan("[x] Leer", "[x] Apuntar los fallos", "[>] Arreglar")
        let path = work.path, places = path.steps.map { path.item(of: $0.id) }
        XCTAssertNotNil(places[0])
        XCTAssertNotEqual(places[0], places[2])
        XCTAssertEqual(places[1], places[2])
        XCTAssertNil(path.item(of: 9))
        XCTAssertEqual(path.steps.map { path.companion(of: $0)?.title }, [nil, "Leer", nil])
    }

    func testAReopenedStepLeadsToTheLastTimeItWasThere() {
        var work = RecordedWork()
        work.plan("[>] Arreglar", "[ ] Probar")
        work.call("read_file", target: "a.py")
        work.plan("[x] Arreglar", "[>] Probar")
        work.call("run_command", command: "pytest", code: 1)
        work.plan("[>] Arreglar", "[ ] Probar")
        XCTAssertEqual(work.path.item(of: 0), work.path.steps[0].visits[1].item)
        XCTAssertNotEqual(work.path.steps[0].visits[0].item, work.path.steps[0].visits[1].item)
    }

    // MARK: - Lo que se lee

    func testTheCardReadsAsOneSentence() {
        var work = RecordedWork()
        work.plan("[>] Medir", "[ ] Arreglar")
        XCTAssertNil(work.path.steps[0].gist)
        work.agent("Tarda **9 s**.\n\nCasi todo, en `history()`.")
        XCTAssertEqual(work.path.steps[0].gist, "Tarda 9 s. Casi todo, en history().")
    }

    func testTimesAreReadAtAGlance() {
        XCTAssertEqual([0.4, 49, 59.6, 89, 1_300, 3_600, 5_970].map(PathStep.roughly),
                       ["1 s", "49 s", "1 min", "1 min", "22 min", "1 h", "1 h 40 min"])
    }
}
