@testable import AlfalfaKit
import XCTest

/// Una conversación larga no congela la app: emparejar las llamadas no lee sus salidas, un grupo abierto
/// sólo lee lo nuevo y lo que llega seguido del motor se junta en una tanda.
final class LongConversationTests: XCTestCase {

    // MARK: - Utilidades

    /// Números al azar que se repiten en cada pasada (SplitMix64).
    private struct Dice: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func start(_ id: Int, _ name: String, target: String? = nil) -> ToolEvent {
        ToolEvent(id: id, role: "tool", text: "Inicio \(name) · {'path': 'archivo\(id % 3).py'}", time: Double(id),
                  tool: ToolInfo(name: name, phase: .start, description: "Llamada \(id)", target: target))
    }

    private func end(_ id: Int, _ name: String, _ result: String = #"{"path": "otro.py", "text": "x"}"#) -> ToolEvent {
        ToolEvent(id: id, role: "tool", text: name + "\n" + result, time: Double(id), tool: ToolInfo(name: name, phase: .end))
    }

    /// Un grupo como los que llegan: inicios, resultados (con y sin su inicio), cierres de la app, avisos del
    /// sistema y eventos de un motor antiguo, sin `herramienta`.
    private func group(_ count: Int, with dice: inout Dice) -> [ToolEvent] {
        let names = ["read_file", "run_command", "edit_file", "web_search"]
        return (1...count).map { id in
            let name = names.randomElement(using: &dice) ?? "read_file"
            switch Int.random(in: 0..<12, using: &dice) {
            case 0...3: return start(id, name, target: id.isMultiple(of: 2) ? "a\(id % 5).py" : nil)
            case 4...7: return end(id, name)
            case 8: return ToolEvent(id: id, role: "tool", text: name, tool: .interruption(of: name))
            case 9: return ToolEvent(id: id, role: "system", text: "Un proceso terminó")
            case 10: return ToolEvent(id: id, role: "tool", text: "Inicio \(name) · {'path': 'viejo.py'}")
            default: return ToolEvent(id: id, role: "tool", text: id.isMultiple(of: 5) ? "" : name + "\n{}")
            }
        }
    }

    // MARK: - Emparejar sin leer las salidas

    func testPairingMatchesTheFullReading() {
        var dice = Dice(state: 7)
        for _ in 0..<400 {
            let events = group(Int.random(in: 1...30, using: &dice), with: &dice)
            let calls = ToolCalls.calls(from: events)
            let open = calls.filter { !$0.finished }
            XCTAssertEqual(ToolCalls.running(in: events), open.last)
            XCTAssertEqual(ToolCalls.open(in: events), open)
            XCTAssertEqual(ToolCalls.hasCalls(in: events), !calls.isEmpty)
        }
    }

    func testFoldedGroupSaysTheSameWithoutReadingTheOutputs() {
        var dice = Dice(state: 11)
        for _ in 0..<400 {
            let events = group(Int.random(in: 1...30, using: &dice), with: &dice)
            let outline = ToolCalls.outline(of: events)
            let entries = ToolCalls.entries(from: events)
            XCTAssertEqual(ToolCalls.summary(outline.calls), ToolCalls.summary(ToolCalls.calls(from: events)))
            XCTAssertEqual(outline.notes, entries.compactMap { if case let .note(event) = $0 { return event } else { return nil } })
        }
    }

    func testGrowingGroupReadsOnlyWhatIsNew() {
        var dice = Dice(state: 13)
        var rows = WorkEntries()
        let events = group(60, with: &dice)
        for count in [0, 1, 2, 5, 9, 30, 60] {
            rows.update(with: Array(events.prefix(count)))
            XCTAssertEqual(rows.entries, ToolCalls.entries(from: Array(events.prefix(count))))
        }
        // Un resultado tardío sustituye al cierre de la app, en medio del grupo: se vuelve a leer.
        var changed = events
        changed[20] = end(20, "read_file", #"{"text": "llegó tarde"}"#)
        rows.update(with: changed)
        XCTAssertEqual(rows.entries, ToolCalls.entries(from: changed))
        // Otra sesión en la misma fila: otro grupo, más corto.
        rows.update(with: Array(events.suffix(3)))
        XCTAssertEqual(rows.entries, ToolCalls.entries(from: Array(events.suffix(3))))
    }

    /// Con 400 llamadas la app se quedaba 20 segundos sin responder: cada paso volvía a leer todas las salidas.
    func testOpeningALongConversationIsQuick() {
        let output = String(repeating: "una línea de salida con texto normal\n", count: 70)
        var rows: [AgentEvent] = [AgentEvent(role: "user", text: "Haz el encargo", time: 1)]
        for id in 1...400 {
            rows.append(AgentEvent(role: "tool", text: "Inicio run_command · {}", time: Double(id),
                                   tool: ToolInfo(name: "run_command", phase: .start, description: "Buscar \(id)")))
            rows.append(AgentEvent(role: "tool", text: "run_command\n" + #"{"exit_code": 0, "output": ""#
                                   + output.replacingOccurrences(of: "\n", with: "\\n") + #""}"#, time: Double(id),
                                   tool: ToolInfo(name: "run_command", phase: .end, exitCode: 0)))
        }
        let begin = Date()
        let timeline = Timeline(history: rows, wrapUp: nil)
        XCTAssertLessThan(Date().timeIntervalSince(begin), 2)
        guard case let .events(_, events)? = timeline.items.last else { return XCTFail("grupo") }
        XCTAssertEqual(events.count, 800)
        XCTAssertNil(ToolCalls.running(in: events))
    }

    // MARK: - El tramo que se pinta

    /// `turns` turnos de `size` filas: el mensaje de la persona y las respuestas.
    private func conversation(_ turns: Int, of size: Int) -> [TimelineItem] {
        (0..<turns).flatMap { turn in
            (0..<size).map { row in
                let id = turn * size + row
                return row == 0 ? .user(id: id, text: "Pregunta \(turn)", queued: false) : .agent(id: id, text: "Fila \(id)")
            }
        }
    }

    func testAShortConversationIsShownWhole() {
        var window = ConversationWindow()
        for count in [0, 1, ConversationWindow.page, ConversationWindow.page + 5] {
            let items = conversation(count, of: 1)
            window.open(items)
            XCTAssertEqual(window.hidden(in: items), 0, "\(count)")
        }
    }

    func testALongConversationOpensAtTheEndAndGrowsUpwards() {
        let items = conversation(50, of: 4)
        var window = ConversationWindow()
        window.open(items)
        var hidden = window.hidden(in: items)
        XCTAssertEqual(hidden, 160, "las últimas 40, desde el mensaje que abre el turno")
        // Lo que llega se añade debajo: lo que se está leyendo no se mueve.
        let grown = items + [.user(id: 900, text: "Otra", queued: false), .agent(id: 901, text: "Hecho")]
        XCTAssertEqual(window.hidden(in: grown), hidden)
        while hidden > 0 {
            window.showEarlier(in: grown)
            XCTAssertLessThan(window.hidden(in: grown), hidden, "cada clic enseña más")
            hidden = window.hidden(in: grown)
        }
        // Al volver a ella, otra vez el final.
        window.open(grown)
        XCTAssertEqual(window.hidden(in: grown), 160)
    }

    func testTheWindowStartsAtTheMessageThatOpensTheTurnOnlyIfItIsNear() {
        var window = ConversationWindow()
        let near = conversation(12, of: 7)
        window.open(near)
        guard case .user = near[window.hidden(in: near)] else { return XCTFail("debe empezar en un mensaje de la persona") }
        XCTAssertGreaterThanOrEqual(near.count - window.hidden(in: near), ConversationWindow.page)
        let far = conversation(2, of: 90)
        window.open(far)
        XCTAssertEqual(far.count - window.hidden(in: far), ConversationWindow.page, "a 50 filas no se va a buscar")
    }

    func testASearchResultIsAlwaysPainted() {
        let items = conversation(100, of: 3)
        for wanted in [0, 4, 77, 150, 299] {
            var window = ConversationWindow()
            window.open(items)
            window.reveal(wanted, in: items)
            XCTAssertLessThanOrEqual(window.hidden(in: items), wanted)
        }
        var window = ConversationWindow()
        window.open(items)
        let before = window
        window.reveal(299, in: items)
        window.reveal(12_345, in: items)
        XCTAssertEqual(window, before, "si ya se ve, o no existe, no se mueve")
    }

    // MARK: - La respuesta que se está escribiendo

    func testOnlyLengtheningTextIsToldApart() {
        var timeline = Timeline()
        timeline.addUser("Hola", queued: false)
        let first = PartialMessage(id: "m1", text: "Uno")
        XCTAssertNil(timeline.lengthened(by: first), "el primer trozo crea la respuesta")
        timeline.apply(.partialMessage(first))
        let item = timeline.items.last?.id
        XCTAssertEqual(timeline.lengthened(by: PartialMessage(id: "m1", text: "Uno dos")), item)
        XCTAssertNil(timeline.lengthened(by: PartialMessage(id: "m2", text: "Otra")), "otra respuesta")
        XCTAssertNil(timeline.lengthened(by: PartialMessage(id: "m1", text: "Uno dos", screens: [ScreenUpdate(view: "v", rev: 1)])),
                     "una pantalla cambia la conversación")
        timeline.apply(.event(AgentEvent(role: "agent", text: "Uno dos tres", time: 2, messageID: "m1")))
        XCTAssertNil(timeline.lengthened(by: PartialMessage(id: "m1", text: "tarde")), "ya terminó")
    }

    func testConsecutivePartialsBecomeOne() {
        func partial(_ id: String, _ text: String) -> AlfalfaMessage { .partialMessage(PartialMessage(id: id, text: text)) }
        let joined = AlfalfaMessage.joiningPartials([partial("a", "1"), partial("a", "12"), .keepingAwake(true),
                                                     partial("a", "123"), partial("b", "x"), partial("b", "xy")])
        XCTAssertEqual(joined, [partial("a", "12"), .keepingAwake(true), partial("a", "123"), partial("b", "xy")])
        XCTAssertEqual(AlfalfaMessage.joiningPartials([]), [])
    }

    // MARK: - Tandas

    @MainActor func testBatchesKeepOrderAndDoNotDelayTheFirst() async throws {
        var received: [[Int]] = []
        let batches = MessageBatches<Int>(every: 0.15) { received.append($0) }
        batches.add(1)
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(received, [[1]], "tras un rato en silencio sale al momento")
        for number in 2...40 { batches.add(number) }
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(received.flatMap { $0 }, Array(1...40), "todos y en orden")
        XCTAssertLessThanOrEqual(received.count, 3, "los que llegan seguidos van juntos")
        batches.add(41)
        batches.add(42)
        batches.flush()
        XCTAssertEqual(received.last?.last, 42, "al cerrarse el proceso no se pierde nada")
        let before = received.count
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(received.count, before, "lo ya entregado no se repite")
    }

    // MARK: - La lista de modelos

    func testModelIndexAnswersLikeTheList() {
        let models = ["gpt-oss:120b", "ollama/deepseek/deepseek-r1:7b", "openai/gpt-6", "openai/gpt-6"].enumerated().map {
            ModelInfo(name: $1, label: "\($0) " + $1, provider: $1.hasPrefix("openai/") ? "openai" : "ollama")
        }
        let index = ModelIndex(models)
        for name in ["gpt-oss:120b", "deepseek/deepseek-r1:7b", "ollama/deepseek/deepseek-r1:7b", "openai/gpt-6",
                     "openai/otro", "suelto", ""] {
            XCTAssertEqual(index.listed(name), ModelProvider.listed(name, in: models), name)
            XCTAssertEqual(index.provider(of: name), ModelProvider.id(of: name, in: models), name)
            XCTAssertEqual(index.info(for: name), models.first { $0.name == ModelProvider.listed(name, in: models) }, name)
        }
    }
}
