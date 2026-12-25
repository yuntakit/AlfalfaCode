@testable import AlfalfaKit
import Foundation

/// Una sesión inventada para las pruebas del recorrido: sus eventos como los guarda el motor, con su hora.
struct RecordedWork {

    // MARK: - Propiedades

    private(set) var timeline = Timeline()
    private(set) var time = 1_000.0
    var turn = "t1"

    var path: SessionPath { timeline.path }

    // MARK: - Métodos públicos

    mutating func user(_ text: String, after seconds: Double = 1) { add("user", text, after: seconds) }
    mutating func agent(_ text: String, after seconds: Double = 1) { add("agent", text, after: seconds) }

    mutating func compact(after seconds: Double = 1) {
        time += seconds
        timeline.appendSaved([AgentEvent(role: "system", text: "Contexto compactado", time: time, turn: turn,
                                         compaction: Compaction(state: .done, reason: "auto", before: 200, after: 20))])
    }

    /// Un `update_plan`: una línea por paso, con su marca («[x] Leer», «[>] Arreglar», «[ ] Probar»). `finishing`: con él
    /// termina un paso, y el motor lo cuenta aparte antes de dar el resultado.
    mutating func plan(_ steps: String..., saying explanation: String? = nil, finishing: Bool = false, tokens: Int? = nil,
                       cost: Double? = nil, after seconds: Double = 1) {
        plan(steps, saying: explanation, finishing: finishing, tokens: tokens, cost: cost, after: seconds)
    }

    mutating func plan(_ steps: [String], saying explanation: String? = nil, finishing: Bool = false, tokens: Int? = nil,
                       cost: Double? = nil, after seconds: Double = 1) {
        let text = ([explanation].compactMap { $0 } + steps).joined(separator: "\n")
        call("update_plan", ["ok": true, "plan": text], finished: finishing ? .some(explanation) : nil, after: seconds) { info in
            info.spent = tokens.map { SpentTotals(tokens: $0, cost: cost) }
        }
    }

    /// Una llamada con su resultado. `lasting`: lo que tarda; `after`: lo que el agente piensa antes.
    mutating func call(_ name: String, _ result: [String: Any] = ["output": "ok"], description: String? = nil,
                       command: String? = nil, target: String? = nil, code: Int? = nil, disposition: String? = nil,
                       finished conclusion: String?? = nil, lasting: Double = 0, after seconds: Double = 1,
                       info change: (inout ToolInfo) -> Void = { _ in }) {
        add("tool", "Inicio \(name) · {}", after: seconds,
            tool: ToolInfo(name: name, phase: .start, description: description, command: command, target: target))
        if let conclusion {
            timeline.appendSaved([AgentEvent(role: "system", text: "Un paso", time: time, turn: turn, sessionNotice: .milestone,
                                             conclusion: conclusion)])
        }
        var end = ToolInfo(name: name, phase: .end, exitCode: code, failed: result["error"] != nil, disposition: disposition)
        change(&end)
        add("tool", name + "\n" + Self.json(result), after: lasting, tool: end)
    }

    /// Una edición, con las huellas en el orden en que las escribe el motor.
    mutating func edit(_ path: String, from before: String, to after: String, lasting: Double = 0) {
        add("tool", "Inicio edit_file · {}", after: 1, tool: ToolInfo(name: "edit_file", phase: .start, target: path))
        add("tool", "edit_file\n{\"path\": \"\(path)\", \"before\": \"\(before)\", \"after\": \"\(after)\"}", after: lasting,
            tool: ToolInfo(name: "edit_file", phase: .end))
    }

    // MARK: - Métodos privados

    /// Como lo escribe Python (`json.dumps`): con un espacio detrás de cada coma y de cada dos puntos.
    private static func json(_ value: Any) -> String {
        switch value {
        case let object as [String: Any]:
            return "{" + object.sorted { $0.key < $1.key }.map { json($0.key) + ": " + json($0.value) }.joined(separator: ", ") + "}"
        case let list as [Any]: return "[" + list.map(json).joined(separator: ", ") + "]"
        default:
            let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }
    }

    private mutating func add(_ role: String, _ text: String, after seconds: Double, tool: ToolInfo? = nil) {
        time += seconds
        timeline.appendSaved([AgentEvent(role: role, text: text, time: time, turn: turn, tool: tool)])
    }
}
