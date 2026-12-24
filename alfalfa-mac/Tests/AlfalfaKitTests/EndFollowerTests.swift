@testable import AlfalfaKit
import XCTest

/// La conversación baja con la respuesta mientras la persona esté abajo, y se queda quieta si subió a leer.
final class EndFollowerTests: XCTestCase {
    /// Una ventana de 500 puntos: por dónde va y lo que ocupa la conversación.
    private func at(_ offset: Double, of content: Double, visible: Double = 500) -> ScrollExtent {
        ScrollExtent(offset: offset, visible: visible, content: content)
    }

    // MARK: - Abajo

    func testAGrowingAnswerIsFollowed() {
        var follower = EndFollower()
        XCTAssertTrue(follower.moved(from: at(500, of: 1000), to: at(500, of: 1022)), "una línea más")
        XCTAssertFalse(follower.moved(from: at(500, of: 1022), to: at(522, of: 1022)), "ya bajó")
        XCTAssertTrue(follower.moved(from: at(522, of: 1022), to: at(522, of: 1900)), "un bloque alto")
        XCTAssertTrue(follower.isFollowing)
    }

    func testAShorterWindowIsFollowedToo() {
        var follower = EndFollower()
        XCTAssertTrue(follower.moved(from: at(500, of: 1000), to: at(500, of: 1000, visible: 420)), "el cuadro creció")
        XCTAssertFalse(follower.moved(from: at(580, of: 1000, visible: 420), to: at(500, of: 1000)), "se ensanchó")
        XCTAssertTrue(follower.isFollowing)
    }

    func testWhatShrinksOrBouncesIsNotGoingUp() {
        var follower = EndFollower()
        XCTAssertFalse(follower.moved(from: at(500, of: 1000), to: at(460, of: 960)), "se quitó la fila de pensar")
        XCTAssertFalse(follower.moved(from: at(490, of: 960), to: at(460, of: 960)), "el rebote del trackpad")
        XCTAssertFalse(follower.moved(from: at(460, of: 960), to: at(455, of: 960)), "unos puntos")
        XCTAssertTrue(follower.isFollowing)
    }

    // MARK: - Leyendo arriba

    func testGoingUpStopsUntilYouComeBack() {
        var follower = EndFollower()
        XCTAssertFalse(follower.moved(from: at(500, of: 1000), to: at(470, of: 1000)))
        XCTAssertFalse(follower.isFollowing, "también si se subió menos que el margen de «Ir al final»")
        XCTAssertFalse(follower.moved(from: at(470, of: 1000), to: at(470, of: 1022)), "lo nuevo no la mueve")
        XCTAssertFalse(follower.moved(from: at(470, of: 1022), to: at(200, of: 1022)))
        XCTAssertFalse(follower.moved(from: at(200, of: 1022), to: at(300, of: 1022)), "baja, pero no llega")
        XCTAssertFalse(follower.isFollowing)
        XCTAssertFalse(follower.moved(from: at(300, of: 1022), to: at(480, of: 1022)))
        XCTAssertTrue(follower.isFollowing, "volvió abajo")
    }

    func testGoingUpWhileTheAnswerGrows() {
        var follower = EndFollower()
        XCTAssertFalse(follower.moved(from: at(500, of: 1000), to: at(480, of: 1022)))
        XCTAssertFalse(follower.isFollowing)
    }

    func testAskingForTheEndFollowsAgain() {
        var follower = EndFollower()
        follower.stop()
        XCTAssertFalse(follower.moved(from: at(0, of: 1000), to: at(0, of: 1100)))
        follower.follow()
        XCTAssertTrue(follower.moved(from: at(0, of: 1100), to: at(0, of: 1200)))
    }

    // MARK: - Lo que abre la persona

    func testOpeningSomethingKeepsItInPlace() {
        var follower = EndFollower()
        XCTAssertFalse(follower.moved(from: at(500, of: 1000), to: at(500, of: 1300), opened: true))
        XCTAssertFalse(follower.isFollowing, "lo abierto se lee desde arriba")
        XCTAssertFalse(follower.moved(from: at(500, of: 1300), to: at(500, of: 1000), opened: true))
        XCTAssertTrue(follower.isFollowing, "al cerrarlo vuelve a verse el final")
        XCTAssertFalse(follower.moved(from: at(500, of: 1000), to: at(500, of: 1030), opened: true))
        XCTAssertTrue(follower.isFollowing, "un clic mientras llega una línea no la para")
    }

    // MARK: - Las líneas técnicas

    func testTheTurnSetupStaysOutOfTheConversation() throws {
        var timeline = Timeline()
        let rows: [[String: Any]] = [
            ["rol": "system", "texto": "openai / gpt-6-luna · Esfuerzo medium", "configuracion": ["id": "x"]],
            ["rol": "system", "texto": "Contexto inicial estimado: sistema 10, instrucciones 2, esquemas 3 tokens."],
            ["rol": "system", "texto": "AGENTS.md · se recortó", "hora": 2]
        ]
        for row in rows { timeline.apply(.event(try XCTUnwrap(AlfalfaMessage.agentEvent(row)))) }
        XCTAssertEqual(timeline.items.count, 1, "los demás avisos del motor siguen saliendo")
        guard case let .events(_, events)? = timeline.items.first else { return XCTFail("sin aviso") }
        XCTAssertEqual(events.map(\.text), ["AGENTS.md · se recortó"])
    }
}
