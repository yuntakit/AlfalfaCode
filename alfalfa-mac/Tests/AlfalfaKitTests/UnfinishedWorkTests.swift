@testable import AlfalfaKit
import XCTest

final class UnfinishedWorkTests: XCTestCase {
    func testNothingRunningAsksNothing() {
        XCTAssertTrue(UnfinishedWork(tasks: []).isEmpty)
        XCTAssertFalse(UnfinishedWork(tasks: [], processes: 1).isEmpty)
        XCTAssertNil(FinishNotice(windowClosedWith: UnfinishedWork(tasks: [])))
    }

    func testTheQuestionNamesWhatWouldStop() {
        let one = UnfinishedWork(tasks: ["Arregla el\ncarrito"])
        XCTAssertEqual(one.question, "¿Salir y detener el encargo en marcha?")
        XCTAssertEqual(one.explanation, "«Arregla el carrito» se queda a medias. Podrás reanudarlo al volver.")
        let two = UnfinishedWork(tasks: ["Uno", "Dos"], processes: 1)
        XCTAssertEqual(two.question, "¿Salir y detener 2 encargos en marcha?")
        XCTAssertEqual(two.explanation, "«Uno» y «Dos» se quedan a medias. Podrás reanudarlos al volver. "
                       + "También se cierra un proceso en segundo plano.")
        XCTAssertEqual(UnfinishedWork(tasks: ["Uno", "Dos", "Tres", "Cuatro", "Cinco"]).explanation,
                       "«Uno», «Dos», «Tres» y 2 más se quedan a medias. Podrás reanudarlos al volver.")
    }

    func testOnlyOpenProcesses() {
        XCTAssertEqual(UnfinishedWork(tasks: [], processes: 1).question,
                       "¿Salir y cerrar el proceso que sigue abierto?")
        XCTAssertEqual(UnfinishedWork(tasks: [], processes: 3).question, "¿Salir y cerrar 3 procesos abiertos?")
    }
}

final class FinishNoticeTests: XCTestCase {
    private func outcome(_ state: String, _ code: Int) -> Outcome {
        Outcome(state: state, summary: "", exitCode: code, tokens: 0)
    }

    func testEachEndingSaysWhatHappenedAndOnlyTheTitle() {
        let done = FinishNotice(outcome: outcome("completed", 0), task: "Arregla el\n carrito")
        XCTAssertEqual(done?.title, "Encargo terminado")
        XCTAssertEqual(done?.body, "Arregla el carrito")
        func title(_ state: String) -> String? { FinishNotice(outcome: outcome(state, 1), task: "x")?.title }
        XCTAssertEqual(title("failed"), "Un encargo no ha podido terminar")
        XCTAssertEqual(title("blocked"), "Un encargo necesita que lo mires")
    }

    func testWhatYouStoppedDoesNotNotify() {
        XCTAssertNil(FinishNotice(outcome: outcome("interrupted", 130), task: "x"))
        XCTAssertNil(FinishNotice(outcome: outcome("cortado", 1), task: "x"))
    }

    func testAQueueNotifiesOnceAndCountsItsFailures() {
        func title(_ state: String, _ jobs: [String]) throws -> String? {
            let rows = jobs.enumerated().map { ["id": "\($0)", "titulo": "t", "estado": $1] }
            let queue = try XCTUnwrap(TaskQueue(value: ["id": "q", "estado": state, "modo": "serie", "encargos": rows]))
            return FinishNotice(queue: queue, task: "x")?.title
        }
        XCTAssertEqual(try title("completada", ["completed", "completed"]), "Cola de encargos terminada")
        XCTAssertEqual(try title("completada", ["completed", "failed", "completed"]),
                       "Cola terminada: 1 de 3 encargos falló")
        XCTAssertEqual(try title("completada", ["blocked", "failed", "completed"]),
                       "Cola terminada: 2 de 3 encargos fallaron")
        XCTAssertNil(try title("cancelada", ["cancelado"]))
        XCTAssertNil(try title("pausada", ["completed"]))
    }
}
