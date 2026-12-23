import AlfalfaKit
import XCTest

/// El apartado «De otros agentes» de la barra lateral.
final class AgentSessionsTests: XCTestCase {
    func testTheEngineSaysWhoLaunchedEachSession() throws {
        let line = #"{"version":2,"tipo":"sesiones","sesiones":["#
            + #"{"id":"a","estado":"completed","cwd":"/tmp/job1","lanzada_por":"Claude Code"},"#
            + #"{"id":"b","estado":"completed","cwd":"/tmp/job1"},{"id":"c","estado":"completed","lanzada_por":""}]}"#
        guard case let .sessions(rows)? = AlfalfaMessage.decode(line: line) else { return XCTFail("sesiones") }
        XCTAssertEqual(rows.map(\.launchedBy), ["Claude Code", nil, nil])
    }

    func testTheFoldedTitleSaysIfSomethingNeedsYou() {
        XCTAssertEqual(AgentSessions.title(count: 14, working: 0, waiting: 0), "De otros agentes (14)")
        XCTAssertEqual(AgentSessions.title(count: 3, working: 1, waiting: 0), "De otros agentes (3) · 1 trabajando")
        XCTAssertEqual(AgentSessions.title(count: 3, working: 2, waiting: 1),
                       "De otros agentes (3) · 1 te espera · 2 trabajando")
        XCTAssertEqual(AgentSessions.title(count: 5, working: 0, waiting: 2), "De otros agentes (5) · 2 te esperan")
    }

    func testEachRowSaysItsFolderAndItsAgent() {
        XCTAssertEqual(AgentSessions.caption(folder: "/private/tmp/x/job8", launchedBy: "Claude Code"), "job8 · Claude Code")
        XCTAssertEqual(AgentSessions.caption(folder: nil, launchedBy: "Codex"), "Codex")
        XCTAssertEqual(AgentSessions.caption(folder: "Sin carpeta", launchedBy: "Codex"), "Codex")
    }

    func testArchivingSaysWhatStays() {
        XCTAssertTrue(AgentSessions.archiveMessage(sessions: 1, running: 0).hasPrefix("Se archiva 1 sesión."))
        let many = AgentSessions.archiveMessage(sessions: 9, running: 2)
        XCTAssertTrue(many.contains("Se archivan 9 sesiones.") && many.contains("Las 2 que están trabajando se quedan."))
        XCTAssertTrue(many.contains("archivos no se tocan"))
    }
}
