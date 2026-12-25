@testable import AlfalfaKit
import XCTest

final class SessionLogTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("transcripcion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func line(_ row: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: row), encoding: .utf8)! + "\n"
    }

    private func append(_ text: String, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func testAnEventIsReadLikeTheSavedHistory() {
        let event = SessionLog.event(fromLine: line(["role": "agent", "text": "Hola", "time": 10.5, "turno": "t1"]))
        XCTAssertEqual(event?.role, "agent")
        XCTAssertEqual(event?.text, "Hola")
        XCTAssertEqual(event?.time, 10.5)
        XCTAssertEqual(event?.turn, "t1")
        let tool = SessionLog.event(fromLine: line([
            "role": "tool", "text": "Inicio read_file", "time": 11,
            "herramienta": ["nombre": "read_file", "fase": "inicio", "descripcion": "Leer x"]]))
        XCTAssertEqual(tool?.tool?.name, "read_file")
        XCTAssertEqual(tool?.tool?.phase, .start)
        XCTAssertEqual(SessionLog.event(fromLine: line(["text": String(repeating: "a", count: 25_000), "time": 1]))?
            .text.count, 20_000)
    }

    func testSkipsWhatTheHistorySkips() {
        XCTAssertNil(SessionLog.event(fromLine: line([
            "role": "system", "time": 1,
            "text": "Anthropic transporte: intento 1/3 falló (sin respuesta a tiempo); reintento en 1 s."])))
        // El aviso final de agotar los intentos sí se enseña, como en --historial.
        XCTAssertNotNil(SessionLog.event(fromLine: line([
            "role": "system", "time": 1, "text": "Anthropic transporte: agotados 3 intentos; la petición no se completó."])))
        XCTAssertNil(SessionLog.event(fromLine: line(["role": "system", "text": "Compactando", "time": 1,
                                                      "compactacion": ["estado": "en_curso"]])))
        XCTAssertNil(SessionLog.event(fromLine: "no es json"))
        XCTAssertNil(SessionLog.event(fromLine: line(["role": "agent", "time": 1])))
    }

    func testTheTailReadsOnlyWhatIsNewAndWaitsForWholeLines() throws {
        let url = SessionLog.url(sessionID: "abc", root: folder)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try append(line(["role": "agent", "text": "uno", "time": 1]) + line(["role": "agent", "text": "dos", "time": 2]),
                   to: url)
        let tail = SessionLogTail(url: url, offset: 0)
        XCTAssertEqual(tail.read(), .events([AgentEvent(role: "agent", text: "uno", time: 1),
                                             AgentEvent(role: "agent", text: "dos", time: 2)]))
        XCTAssertEqual(tail.read(), .events([]))
        let tres = line(["role": "agent", "text": "tres", "time": 3])
        try append(String(tres.prefix(10)), to: url)
        XCTAssertEqual(tail.read(), .events([]))
        try append(String(tres.dropFirst(10)), to: url)
        XCTAssertEqual(tail.read(), .events([AgentEvent(role: "agent", text: "tres", time: 3)]))
    }

    func testSkipsWhatTheHistoryAlreadyShowedAndRestartsIfTheFileShrinks() throws {
        let url = folder.appendingPathComponent("s.jsonl")
        try append(line(["role": "agent", "text": "ya pintado", "time": 5]) + line(["role": "agent", "text": "nuevo", "time": 6]),
                   to: url)
        let tail = SessionLogTail(url: url, offset: 0, after: 5)
        XCTAssertEqual(tail.read(), .events([AgentEvent(role: "agent", text: "nuevo", time: 6)]))
        try Data().write(to: url)
        XCTAssertEqual(tail.read(), .restart)
    }

    func testAnExternalApprovalUpdatesInPlaceAndSurvivesReopening() throws {
        let url = folder.appendingPathComponent("session.jsonl")
        let request = ["id": "m_approval", "herramienta": "run_command", "motivo": "modo", "alcance": "Una vez, Sesión"]
        let pendingRow: [String: Any] = ["text": "Compilar", "time": 1, "aprobacion_historial": request]
        let pending = try XCTUnwrap(SessionLog.event(fromLine: line(pendingRow)))
        var timeline = Timeline(history: [pending], wrapUp: nil, running: true)
        guard case let .info(id, title, _) = try XCTUnwrap(timeline.items.first) else { return XCTFail() }
        XCTAssertEqual(title, "Esperando aprobación")
        XCTAssertTrue(timeline.pendingPermissions.isEmpty)

        var resolved = request
        resolved["resultado"] = "Aprobación concedida"
        resolved["alcance"] = "Sesión"
        resolved["cliente"] = "Cliente de prueba"
        let resolvedRow: [String: Any] = ["text": "Compilar", "time": 2, "aprobacion_historial": resolved]
        let tail = SessionLogTail(url: url, offset: 0, after: 1)
        try append(line(pendingRow) + line(resolvedRow), to: url)
        guard case let .events(events) = tail.read() else { return XCTFail() }
        XCTAssertEqual(events.count, 1)
        timeline.appendSaved(events)

        let reopened = Timeline(history: [pending] + events, wrapUp: nil)
        XCTAssertEqual(timeline.items, reopened.items)
        XCTAssertEqual(reopened.items.count, 1)
        guard case let .info(resolvedID, resolvedTitle, rows) = try XCTUnwrap(reopened.items.first) else {
            return XCTFail()
        }
        XCTAssertEqual(resolvedID, id)
        XCTAssertEqual(resolvedTitle, "Aprobación concedida")
        XCTAssertTrue(rows.contains(InfoRow("Resolvió", "Cliente de prueba")))
        XCTAssertTrue(rows.contains(InfoRow("Alcance", "Sesión")))
    }

    func testThePauseAndMilestoneStayVisibleOutsideTheToolLog() throws {
        let milestone = try XCTUnwrap(SessionLog.event(fromLine: line([
            "text": "Mapa\nVerificado en el visor.\nSiguiente paso: Sonido", "time": 1,
            "hito": ["paso": "Mapa", "explicacion": "Verificado en el visor.", "pendiente": "Sonido"]
        ])))
        let pause = try XCTUnwrap(SessionLog.event(fromLine: line([
            "text": "900 de 1.000 tokens. Siguiente petición: 150.",
            "time": 2, "turno": "t1", "pausa": ["agotado": "tokens", "gastado": 900, "tope": 1000, "estimado": 150]
        ])))
        let timeline = Timeline(history: [milestone, pause], wrapUp: nil)
        XCTAssertEqual(timeline.items, [
            .conclusion(id: 1, text: "Verificado en el visor."),
            .info(id: 2, title: "Sesión en pausa", rows: [InfoRow("", pause.text)]),
        ])
        var live = Timeline()
        live.apply(.event(milestone))
        live.apply(.event(pause))
        live.apply(.turnFinished(Outcome(state: "blocked", summary: pause.text, exitCode: 1, tokens: 900, turn: "t1")))
        XCTAssertEqual(live.items, timeline.items)
        XCTAssertEqual(live.status, .blocked)
    }

    func testARunningSessionKeepsItsOpenToolUntilItsEndArrives() {
        let start = AgentEvent(role: "tool", text: "Inicio read_file", time: 2,
                               tool: ToolInfo.parse(["nombre": "read_file", "fase": "inicio", "descripcion": "Leer x"]))
        let end = AgentEvent(role: "tool", text: "Fin read_file", time: 3,
                             tool: ToolInfo.parse(["nombre": "read_file", "fase": "fin"]))
        let history = [AgentEvent(role: "user", text: "Haz algo", time: 1), start]
        func open(_ timeline: Timeline) -> Int {
            timeline.items.reduce(0) { count, item in
                guard case let .events(_, events) = item else { return count }
                return count + ToolCalls.open(in: events).count
            }
        }
        var running = Timeline(history: history, wrapUp: nil, running: true)
        XCTAssertEqual(open(running), 1)
        running.appendSaved([end])
        XCTAssertEqual(open(running), 0)
        running.updateSavedTotals(tokens: 1234, cost: 0.5)
        XCTAssertEqual(running.totalTokens, 1234)
        XCTAssertEqual(running.totalCost, 0.5)
        // Guardada y sin proceso: lo que quedó abierto, quedó cortado.
        XCTAssertEqual(open(Timeline(history: history, wrapUp: nil)), 0)
    }
}
