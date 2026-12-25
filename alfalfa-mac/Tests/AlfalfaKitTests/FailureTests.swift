@testable import AlfalfaKit
import XCTest

/// Un turno que falla queda «fallida», con su motivo en la conversación, y se puede reintentar.
final class FailureTests: XCTestCase {
    private let rejected = "Anthropic HTTP 401: falta de acceso; revisa la clave de Anthropic en Proveedores; "
        + "no se reintenta."

    private func finished(_ state: String, _ summary: String, _ code: Int = 1) -> AlfalfaMessage {
        .turnFinished(Outcome(state: state, summary: summary, exitCode: code, tokens: 1))
    }

    private func failures(_ timeline: Timeline) -> [String] {
        timeline.items.compactMap { if case let .failure(_, text) = $0 { return text } else { return nil } }
    }

    // MARK: - El estado

    func testAFailedTurnIsNotReady() {
        var timeline = Timeline()
        timeline.apply(finished("failed", rejected))
        XCTAssertEqual(timeline.status, .failed(rejected))
        XCTAssertEqual(timeline.status.label, "fallida")
        XCTAssertFalse(timeline.status.isRunning)
        XCTAssertTrue(timeline.status.isActive, "el proceso sigue abierto: se puede escribir")
        XCTAssertEqual(failures(timeline), [rejected])
        XCTAssertEqual(timeline.lastFailureID, timeline.items.last?.id)
    }

    func testStoppingATurnIsNotAFailure() {
        var timeline = Timeline()
        timeline.apply(finished("cortado", "Turno interrumpido por el usuario."))
        XCTAssertEqual(timeline.status, .idle)
        XCTAssertEqual(failures(timeline), [])
    }

    func testAnotherMessageWorksAgain() {
        var timeline = Timeline()
        timeline.apply(finished("failed", rejected))
        timeline.apply(.event(AgentEvent(role: "system", text: "Un proceso terminó", time: 1)))
        XCTAssertEqual(timeline.status, .failed(rejected), "un aviso entre turnos no es trabajo")
        timeline.apply(.event(AgentEvent(role: "user", text: FailureReason.retryMessage, time: 2)))
        XCTAssertEqual(timeline.status, .working)
        timeline.apply(finished("completed", "Hecho", 0))
        XCTAssertEqual(timeline.status, .idle)
        XCTAssertEqual(failures(timeline), [rejected], "lo que pasó se queda en la conversación")
    }

    func testTheProcessIsReleasedAsWithAnyFinishedTurn() {
        XCTAssertEqual(ReleasePolicy.onLeave(status: .failed("x")), .closeNow)
        XCTAssertEqual(ReleasePolicy.onUpdate(status: .failed("x")), .closeNow)
        XCTAssertTrue(ReleasePolicy.isParked(.failed("x")))
        XCTAssertFalse(ReleasePolicy.isParked(.interrupted))
    }

    // MARK: - El motivo, una sola vez

    func testTheReasonIsNotRepeated() {
        var timeline = Timeline()
        timeline.apply(.error("No se pudo iniciar"))
        timeline.apply(.finished(Outcome(state: "failed", summary: "No se pudo iniciar", exitCode: 1, tokens: 0)))
        XCTAssertEqual(timeline.items.count, 1, "el aviso con ese mismo texto pasa a ser el fallo")
        XCTAssertEqual(failures(timeline), ["No se pudo iniciar"])

        var both = Timeline()
        both.apply(finished("failed", rejected))
        both.apply(.finished(Outcome(state: "failed", summary: rejected, exitCode: 1, tokens: 1)))
        XCTAssertEqual(failures(both), [rejected], "el cierre del proceso cuenta el mismo fallo")
    }

    func testWhatTheAgentAlreadySaidIsNotRepeatedEither() {
        var timeline = Timeline()
        timeline.apply(.event(AgentEvent(role: "agent", text: "No tengo saldo", time: 1)))
        timeline.apply(finished("failed", "No tengo saldo"))
        XCTAssertEqual(failures(timeline), [""])
    }

    func testAnUnrelatedNoticeStaysANotice() {
        var timeline = Timeline()
        timeline.addNotice("Llevas el 80 % del presupuesto")
        timeline.apply(finished("failed", ""))
        XCTAssertEqual(timeline.items.count, 2)
        XCTAssertEqual(failures(timeline), [""])
    }

    // MARK: - Al volver a abrirla

    func testASavedSessionKeepsItsFailure() throws {
        let (events, failure) = try history(#""estado":"failed","resumen":"Sin conexión""#)
        XCTAssertEqual(failure, "Sin conexión")
        let saved = Timeline(history: events, wrapUp: nil, failure: failure)
        XCTAssertEqual(saved.status, .failed("Sin conexión"))
        XCTAssertEqual(failures(saved), ["Sin conexión"])
        XCTAssertNil(try history(#""estado":"completed","resumen":"x""#).failure)
        XCTAssertNil(try history(#""tokens":0"#).failure, "un motor anterior no lo dice")
        XCTAssertEqual(Timeline(history: events, wrapUp: nil).status, .idle)
    }

    private func history(_ fields: String) throws -> (events: [AgentEvent], failure: String?) {
        let line = #"{"version":2,"tipo":"historial","sesion":"abc","eventos":[{"rol":"user","texto":"Hola"}],"#
            + fields + "}"
        let message = try XCTUnwrap(AlfalfaMessage.decode(line: line))
        guard case let .history(_, events, _, _, _, _, failure) = message else { throw CancellationError() }
        return (events, failure)
    }

    // MARK: - Qué se ofrece

    func testAccessProblemsPointToProviders() {
        XCTAssertTrue(FailureReason.isAboutAccess(rejected))
        XCTAssertTrue(FailureReason.isAboutAccess("Falta la clave de OpenAI: guárdala con `alfalfa --save-key`."))
        XCTAssertTrue(FailureReason.isAboutAccess("Ollama HTTP 401: falta de acceso; inicia sesión en Ollama"))
        XCTAssertFalse(FailureReason.isAboutAccess("Ollama: no respondió a tiempo (timed out); espera y reintenta."))
        XCTAssertFalse(FailureReason.isAboutAccess(""))
    }

    func testEachFailureOffersWhatFixesIt() {
        let closed = "Ollama: fallo de conexión; revisa la red o el servicio de Ollama y reintenta. Detalle del "
            + "proveedor: All connection attempts failed"
        let noSession = "Claude Code no tiene una sesión iniciada o ha caducado. Ejecuta `claude auth login`"
        XCTAssertEqual(FailureReason.fix(for: closed), .openOllama)
        XCTAssertEqual(FailureReason.fix(for: "Ollama HTTP 401: falta de acceso; inicia sesión en Ollama por…"),
                       .signInToOllama)
        XCTAssertEqual(FailureReason.fix(for: noSession), .signInToClaudeCode)
        XCTAssertEqual(FailureReason.fix(for: rejected), .openProviders)
        XCTAssertEqual(FailureReason.fix(for: "Plan de ChatGPT HTTP 401: Conecta tu plan con `alfalfa --connect "
                                         + "chatgpt` o desde Ajustes ▸ Proveedores."), .openProviders)
        XCTAssertNil(FailureReason.fix(for: "OpenAI: fallo de conexión; revisa la red y reintenta."))
        XCTAssertNil(FailureReason.fix(for: ""))
    }

    func testRetryingComesFirstOnlyWhenItCanHelp() {
        XCTAssertTrue(FailureReason.isDefinitive("modelo inexistente en OpenAI; elige otro modelo; no se reintenta."))
        XCTAssertTrue(FailureReason.isDefinitive(rejected))
        XCTAssertTrue(FailureReason.isDefinitive("No se encontró Claude Code (`claude`). Instálalo y vuelve."))
        XCTAssertTrue(FailureReason.isDefinitive("El plan de ChatGPT no tiene cuota disponible para esta petición."))
        XCTAssertFalse(FailureReason.isDefinitive("saturación o cuota llena; espera y reintenta más tarde."))
        XCTAssertFalse(FailureReason.isDefinitive("fallo de conexión; revisa la red o el servicio de Ollama."),
                       "con un Ollama de otro equipo, puede haber sido la red")
        XCTAssertFalse(FailureReason.isDefinitive("causa desconocida; no se reintenta automáticamente ni se asume una"))
    }
}
