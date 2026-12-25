@testable import AlfalfaKit
import XCTest

/// El recorrido: los pasos del plan en el orden en que pasaron, a cuáles volvió el agente y cuáles añadió.
final class SessionPathTests: XCTestCase {

    // MARK: - Orden y estado

    func testTheStepsComeInTheOrderTheyHappened() {
        var work = RecordedWork()
        work.plan("[>] Leer el código", "[ ] Arreglar la suma", "[ ] Probarlo")
        XCTAssertEqual(work.path.steps.map(\.title), ["Leer el código"])
        XCTAssertEqual(work.path.pending, ["Arreglar la suma", "Probarlo"])
        XCTAssertEqual(work.path.current, 0)
        // Se salta uno del plan: el recorrido dice lo que hizo, no lo que tocaba.
        work.plan("[x] Leer el código", "[ ] Arreglar la suma", "[>] Probarlo")
        work.plan("[x] Leer el código", "[>] Arreglar la suma", "[x] Probarlo")
        XCTAssertEqual(work.path.steps.map(\.title), ["Leer el código", "Probarlo", "Arreglar la suma"])
        XCTAssertEqual(work.path.steps.map(\.isDone), [true, true, false])
        XCTAssertEqual(work.path.pending, [])
        work.plan("[x] Leer el código", "[x] Arreglar la suma", "[x] Probarlo")
        XCTAssertNil(work.path.current)
        XCTAssertTrue(work.path.steps.allSatisfy(\.isDone))
        XCTAssertEqual(work.path.returns, [])
    }

    func testOneStepIsNotAPath() {
        var work = RecordedWork()
        XCTAssertFalse(work.path.isWorthShowing)
        work.plan("[>] Arreglar la suma")
        XCTAssertFalse(work.path.isWorthShowing)
        work.plan("[>] Arreglar la suma", "[ ] Probarlo")
        XCTAssertTrue(work.path.isWorthShowing)
    }

    func testAStepDoneAlongWithAnotherHasNoVisits() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Apuntar los fallos", "[ ] Arreglar")
        work.plan("[x] Leer", "[x] Apuntar los fallos", "[>] Arreglar")
        XCTAssertEqual(work.path.steps.map(\.title), ["Leer", "Apuntar los fallos", "Arreglar"])
        XCTAssertEqual(work.path.steps.map(\.visits.count), [1, 0, 1])
        XCTAssertTrue(work.path.steps[1].isDone)
        XCTAssertFalse(work.path.steps[1].isAdded)
    }

    // MARK: - Lo que contó

    func testWhatItSaidWhenItFinishedIsTheConclusion() {
        var work = RecordedWork()
        work.plan("[>] Medir", "[ ] Arreglar", saying: "Empiezo por medir.")
        work.agent("Tarda 9 s al abrir.")
        work.plan("[>] Medir", "[ ] Arreglar", saying: "Repito la medida en frío.")
        work.plan("[x] Medir", "[>] Arreglar", saying: "Casi todo se va en leer el historial.")
        let first = work.path.steps[0]
        XCTAssertEqual(first.conclusion, "Casi todo se va en leer el historial.")
        XCTAssertEqual(first.notes.map(\.text), ["Empiezo por medir.", "Tarda 9 s al abrir.", "Repito la medida en frío."])
        XCTAssertEqual(first.says, "Casi todo se va en leer el historial.")
        XCTAssertEqual(work.path.steps[1].notes, [])
        XCTAssertNil(work.path.steps[1].says)
    }

    // MARK: - Pasos reescritos, añadidos y planes nuevos

    func testARewrittenStepIsTheSame() {
        var work = RecordedWork()
        work.plan("[>] Revisar el carrito con cupones", "[ ] Probar")
        work.plan("[>] Revisar el carrito en serie con cupones", "[ ] Probar")
        XCTAssertEqual(work.path.steps.map(\.title), ["Revisar el carrito en serie con cupones"])
        XCTAssertEqual(work.path.current, 0)
        XCTAssertEqual(work.path.dropped, [])
        // También si es lo único que queda del plan.
        work.plan("[x] Revisar el carrito en serie", "[>] Publicar")
        XCTAssertEqual(work.path.steps.map(\.title), ["Revisar el carrito en serie", "Publicar"])
        XCTAssertNil(work.path.steps[1].newPlan)
        XCTAssertEqual(work.path.dropped, ["Probar"])
    }

    func testAnAddedStepSaysWhy() {
        var work = RecordedWork()
        work.plan("[>] Arreglar la suma", "[ ] Probarlo")
        work.plan("[x] Arreglar la suma", "[>] Arreglar la resta", "[ ] Probarlo", saying: "La resta fallaba igual.")
        XCTAssertEqual(work.path.steps[0].conclusion, "La resta fallaba igual.")
        XCTAssertTrue(work.path.steps[1].isAdded)
        XCTAssertEqual(work.path.steps[1].reason, "La resta fallaba igual.")
        work.plan("[x] Arreglar la suma", "[x] Arreglar la resta", "[>] Probarlo")
        XCTAssertFalse(work.path.steps[2].isAdded, "estaba en el plan desde el principio")
    }

    func testAnotherPlanLeavesTheStepHalfDone() {
        var work = RecordedWork()
        work.plan("[x] Leer", "[>] Dibujar el mapa", "[ ] Animar el mapa")
        work.compact()
        work.plan("[>] Escribir una guía", "[ ] Medir los tiempos", saying: "Sigo desde el resumen.")
        XCTAssertEqual(work.path.steps.map(\.title), ["Leer", "Dibujar el mapa", "Escribir una guía"])
        XCTAssertEqual(work.path.steps.map(\.isDone), [true, false, false])
        XCTAssertNotNil(work.path.steps[1].end)
        XCTAssertEqual(work.path.steps[2].newPlan, .compaction)
        XCTAssertEqual(work.path.steps[2].reason, "Sigo desde el resumen.")
        XCTAssertFalse(work.path.steps[2].isAdded)
        XCTAssertEqual(work.path.dropped, ["Animar el mapa"])
        // Lo que se añade después al plan nuevo sí cuenta como añadido.
        work.plan("[x] Escribir una guía", "[>] Enviar el correo", "[ ] Medir los tiempos")
        XCTAssertTrue(work.path.steps[3].isAdded)
        XCTAssertNil(work.path.steps[3].newPlan)
    }

    /// «Probar» sale en casi todos los planes: que se llame igual no lo hace el de antes.
    func testAGenericStepOfTheNextJobIsNotTheOldOne() {
        var work = RecordedWork()
        work.plan("[>] Arreglar la suma", "[ ] Probar")
        work.plan("[x] Arreglar la suma", "[x] Probar")
        work.turn = "t2"
        work.user("Ahora cambia el color")
        work.plan("[>] Cambiar el color", "[ ] Probar")
        XCTAssertEqual(work.path.steps.map(\.title), ["Arreglar la suma", "Probar", "Cambiar el color"])
        XCTAssertEqual(work.path.steps[2].newPlan, .message)
        XCTAssertEqual(work.path.pending, ["Probar"])
        XCTAssertTrue(work.path.steps[1].isDone)
        work.plan("[x] Cambiar el color", "[>] Probar")
        XCTAssertEqual(work.path.steps.count, 4)
        XCTAssertEqual(work.path.returns, [])
    }

    // MARK: - Volver atrás

    func testReopeningAStepGoesBackToIt() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar", "[ ] Probar")
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar")
        work.plan("[x] Leer", "[x] Arreglar", "[>] Probar", saying: "Suma bien.")
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar", saying: "Con negativos sigue fallando.")
        XCTAssertEqual(work.path.steps.count, 3)
        XCTAssertEqual(work.path.current, 1)
        XCTAssertFalse(work.path.steps[1].isDone)
        XCTAssertEqual(work.path.steps[1].visits.count, 2)
        XCTAssertEqual(work.path.returns, [PathReturn(from: 2, to: 1, files: [])])
        XCTAssertEqual(work.path.returns[0].label, "lo retomó")
        // Al seguir con el que quedó a medias no vuelve a ninguna parte: sigue.
        work.plan("[x] Leer", "[x] Arreglar", "[>] Probar", saying: "Ahora sí.")
        XCTAssertEqual(work.path.returns.count, 1)
        XCTAssertEqual(work.path.steps[1].conclusion, "Ahora sí.")
        XCTAssertTrue(work.path.steps[1].notes.contains { $0.text == "Suma bien." })
    }

    func testTheSamePlanReopenedAfterFinishingIsNotAnotherPlan() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar")
        work.plan("[x] Leer", "[>] Arreglar")
        work.plan("[x] Leer", "[x] Arreglar")
        work.turn = "t2"
        work.user("Sigue fallando")
        work.plan("[x] Leer", "[>] Arreglar")
        XCTAssertEqual(work.path.steps.count, 2)
        XCTAssertEqual(work.path.steps[1].visits.count, 2)
        XCTAssertNil(work.path.steps[1].newPlan)
        XCTAssertEqual(work.path.returns, [], "retomar el último paso no es ir hacia atrás")
    }

    func testTouchingAFileLeftInAnEarlierStepGoesBackToIt() {
        var work = RecordedWork()
        work.plan("[>] Motor", "[ ] Menú", "[ ] Sonido", "[ ] Remate")
        work.edit("motor.py", from: "a1", to: "a2")
        work.plan("[x] Motor", "[>] Menú", "[ ] Sonido", "[ ] Remate")
        work.edit("motor.py", from: "a2", to: "a3")
        work.edit("menu.py", from: "NEW", to: "b1")
        XCTAssertEqual(work.path.returns, [], "seguir con el mismo archivo es seguir")
        work.plan("[x] Motor", "[x] Menú", "[>] Sonido", "[ ] Remate")
        work.edit("sonido.py", from: "NEW", to: "c1")
        work.edit("menu.py", from: "b1", to: "b1")
        work.plan("[x] Motor", "[x] Menú", "[x] Sonido", "[>] Remate")
        work.edit("sonido.py", from: "c1", to: "c2")
        work.edit("ui/menu.py", from: "NEW", to: "d1")
        XCTAssertEqual(work.path.returns, [], "ni un archivo nuevo ni el del paso anterior son volver")
        work.edit("menu.py", from: "b1", to: "b2")
        work.edit("motor.py", from: "a3", to: "a4")
        work.edit("motor.py", from: "a4", to: "a5")
        XCTAssertEqual(work.path.returns, [PathReturn(from: 3, to: 1, files: ["menu.py", "motor.py"])])
        XCTAssertEqual(work.path.returns[0].label, "volvió a menu.py y 1 más")
        XCTAssertEqual(work.path.returns(from: 3).count, 1)
        XCTAssertEqual(work.path.returns(from: 2), [])
    }

    // MARK: - Tiempo y gasto

    func testNeitherThePausesNorThePermissionsAreWork() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar")
        work.call("read_file", lasting: 4, after: 6)
        // El turno acabó aquí y el siguiente mensaje llegó una hora después.
        work.turn = "t2"
        work.user("Sigue", after: 3600)
        work.call("read_file", lasting: 5, after: 5)
        XCTAssertEqual(work.path.steps[0].worked, 20, accuracy: 0.01)
        var path = work.path
        path.ask("p1", at: work.time + 2)
        path.tick(work.time + 30, turn: "t2")
        path.answer("p1", at: work.time + 62)
        path.tick(work.time + 65, turn: "t2")
        XCTAssertEqual(path.steps[0].worked, 25, accuracy: 0.01)
        XCTAssertEqual(path.steps[0].waited, 60, accuracy: 0.01)
    }

    /// En una sesión guardada, la pregunta y la respuesta son dos apuntes con su hora.
    func testASavedPermissionIsNotWorkEither() throws {
        var work = RecordedWork()
        work.plan("[>] Publicar", "[ ] Avisar")
        var timeline = work.timeline
        for (after, result) in [(4.0, nil), (64.0, "aprobada")] as [(Double, String?)] {
            var approval = ["id": "p1", "herramienta": "run_command", "motivo": "network", "alcance": "la sesión"]
            approval["resultado"] = result
            let row: [String: Any] = ["role": "system", "text": "Publicar la web", "time": work.time + after, "turno": "t1",
                                      "aprobacion_historial": approval]
            let line = String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self)
            timeline.appendSaved([try XCTUnwrap(SessionLog.event(fromLine: line))])
        }
        XCTAssertEqual(timeline.path.steps[0].waited, 60, accuracy: 0.01)
        XCTAssertEqual(timeline.path.steps[0].worked, 4, accuracy: 0.01)
    }

    func testEachStepKnowsWhatItSpent() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar", tokens: 1_000, cost: 0.10)
        work.plan("[x] Leer", "[>] Arreglar", tokens: 41_000, cost: 0.35)
        work.plan("[x] Leer", "[x] Arreglar", tokens: 61_000, cost: 0.36)
        XCTAssertEqual(work.path.steps.map(\.tokens), [40_000, 20_000])
        XCTAssertEqual(work.path.steps[0].cost ?? 0, 0.25, accuracy: 0.0001)
        var old = RecordedWork()
        old.plan("[>] Leer", "[ ] Arreglar")
        old.plan("[x] Leer", "[>] Arreglar")
        XCTAssertNil(old.path.steps[0].tokens, "un motor anterior no lo dice, y 0 sería mentira")
    }

    // MARK: - Su sitio en la conversación

    func testEachStepStartsItsOwnGroup() {
        var work = RecordedWork()
        work.user("Arregla la suma")
        work.plan("[>] Leer", "[ ] Arreglar")
        work.call("read_file", target: "a.py")
        work.call("read_file", target: "b.py")
        work.plan("[x] Leer", "[>] Arreglar")
        work.call("run_command", command: "pytest -q", code: 0)
        let groups = work.timeline.items.compactMap { item -> (Int, [ToolCall])? in
            guard case let .events(id, events) = item else { return nil }
            return (id, ToolCalls.calls(from: events))
        }
        XCTAssertEqual(groups.map { $0.1.map(\.name) }, [["update_plan", "read_file", "read_file"],
                                                        ["update_plan", "run_command"]])
        XCTAssertEqual(work.path.step(openedAt: groups[0].0)?.title, "Leer")
        XCTAssertEqual(work.path.step(openedAt: groups[1].0)?.title, "Arreglar")
        XCTAssertEqual(work.path.steps.map { $0.visits[0].item }, groups.map(\.0))
        // Contar cómo va sin cambiar de paso no parte nada, ni acabar el último.
        work.plan("[x] Leer", "[>] Arreglar", saying: "Falta una.")
        work.plan("[x] Leer", "[x] Arreglar")
        XCTAssertEqual(work.timeline.items.count, 3)
    }

    /// El motor cuenta que un paso terminó antes de dar el resultado del plan con el que empieza el siguiente.
    func testTheConclusionGoesBelowTheStepThatEnded() {
        func shape(_ work: RecordedWork) -> [String] {
            work.timeline.items.map { item in
                switch item {
                case let .events(id, events):
                    let calls = ToolCalls.calls(from: events)
                    XCTAssertTrue(calls.allSatisfy(\.finished), "ninguna se queda sin su resultado")
                    return (work.path.step(openedAt: id)?.title ?? "—") + ": " + calls.map(\.name).joined(separator: ", ")
                case let .conclusion(_, text), let .agent(_, text): return text
                default: return "otro"
                }
            }
        }
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar", "[ ] Probar")
        work.call("read_file")
        work.plan("[x] Leer", "[>] Arreglar", "[ ] Probar", saying: "Está en a.py.", finishing: true)
        XCTAssertEqual(shape(work), ["Leer: update_plan, read_file", "Está en a.py.", "Arreglar: update_plan"])
        // Aunque el plan llegue solo, detrás de un mensaje.
        work.call("edit_file")
        work.agent("Lo pruebo.")
        work.plan("[x] Leer", "[x] Arreglar", "[>] Probar", saying: "Suma bien.", finishing: true)
        XCTAssertEqual(Array(shape(work).dropFirst(2)),
                       ["Arreglar: update_plan, edit_file", "Lo pruebo.", "Suma bien.", "Probar: update_plan"])
        // Sin nada que contar no hay nada que enseñar: el punto verde ya dice que acabó.
        work.plan("[x] Leer", "[x] Arreglar", "[x] Probar", finishing: true)
        XCTAssertEqual(shape(work).last, "Probar: update_plan, update_plan")
    }

    func testAPlanThatFailedChangesNothing() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar")
        work.call("update_plan", ["error": "Argumentos de update_plan inválidos."])
        XCTAssertEqual(work.path.steps.count, 1)
        XCTAssertEqual(work.path.current, 0)
    }

    // MARK: - Lecturas

    func testReadsThePlanFromItsResult() {
        let text = #"update_plan\#n{"ok": true, "plan": "Va bien.\nFalta medir.\n[x] Leer\n[>] Medir\ny comparar\n[ ] Contar"}"#
        XCTAssertEqual(Plan(output: text), Plan(steps: [PlanStep("Leer", .completed), PlanStep("Medir y comparar", .inProgress),
                                                        PlanStep("Contar", .pending)],
                                                explanation: "Va bien.\nFalta medir."))
        XCTAssertNil(Plan(output: "update_plan\n{\"error\": \"no\"}"))
        XCTAssertNil(Plan(output: "update_plan"))
    }

    func testReadsTheFilesOfAPatchEvenIfItIsCutShort() {
        let text = #"apply_patch\#n{"truncated": true, "text": "…"} {"changes": [{"path": "a \"b\".py", "before": "NEW", "#
            + #""after": "0f"}, {"path": "c.py", "before": "1a", "after": "DELETED"}, {"path": "d.py", "bef"#
        XCTAssertEqual(FileEdit.list(in: text), [FileEdit(path: "a \"b\".py", before: "NEW", after: "0f"),
                                                 FileEdit(path: "c.py", before: "1a", after: "DELETED")])
        XCTAssertEqual(FileEdit.list(in: "edit_file\n{\"error\": \"no\"}"), [])
    }

    func testShortTitles() {
        let titles = [
            "Leer el código": "Leer el código",
            "Revisar el carrito en serie, con cupones de entrada": "Revisar el carrito en serie",
            "Mejorar el modelo del precio y volver a medir": "Mejorar el modelo del precio",
            "Ajustar los importes del carro durante el pago final": "Ajustar los importes",
            "Leer, y ya": "Leer, y ya",
            "Abrir https://ejemplo.com:8080 a mano": "Abrir https://ejemplo.com:8080 a mano"
        ]
        for (title, short) in titles { XCTAssertEqual(PathTitle.short(title), short) }
        XCTAssertEqual(PathTitle.clean("Corregir `runtime.py`\n y **probar**"), "Corregir runtime.py y probar")
    }
}
