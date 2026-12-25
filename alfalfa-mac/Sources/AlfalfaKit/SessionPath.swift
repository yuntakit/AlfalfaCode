import Foundation

/// Algo que contó el agente mientras hacía un paso.
public struct PathNote: Equatable, Sendable {
    public let time: Double
    public let text: String
}

/// Un rato que el agente esperó tu permiso.
public struct PathWait: Equatable, Sendable {
    public let start: Double
    public let end: Double
}

/// Una vez que un paso estuvo en curso. Casi siempre hay una; otra más si el agente volvió a él.
public struct PathVisit: Equatable, Sendable {
    /// El elemento de la conversación donde empieza.
    public internal(set) var item: Int
    /// Los avisos del plan que la abrieron y la cerraron: lo que hizo en medio tiene su id entre los dos.
    public let opened: Int
    public internal(set) var closed: Int?
    public let start: Double
    public internal(set) var end: Double?
    /// Segundos de trabajo: ni la pausa entre un turno y el siguiente ni lo que esperó tu permiso.
    public internal(set) var worked: Double = 0
    public internal(set) var waits: [PathWait] = []

    func contains(_ id: Int) -> Bool { id > opened && closed.map { id < $0 } ?? true }
}

/// Lo que hubo justo antes de que el agente cambiara un plan por otro.
public enum NewPlanCause: Equatable, Sendable {
    case message, compaction, other
}

/// Un paso del recorrido. Uno al que se vuelve es el mismo, con otra visita.
public struct PathStep: Equatable, Identifiable, Sendable {
    /// Su sitio en el recorrido, desde 0.
    public let id: Int
    public internal(set) var title: String { didSet { shortTitle = PathTitle.short(title) } }
    /// El que cabe en la miga de pan.
    public private(set) var shortTitle: String
    /// El agente lo dio por terminado.
    public internal(set) var isDone: Bool
    /// Vacío si se dio por hecho sin haber estado en curso: se hizo junto con otro.
    public internal(set) var visits: [PathVisit] = []
    public internal(set) var notes: [PathNote] = []
    /// Lo que dijo al darlo por terminado.
    public internal(set) var conclusion: String?
    /// Entró en el plan con el trabajo ya empezado.
    public internal(set) var isAdded: Bool
    /// Con él empieza otro plan.
    public internal(set) var newPlan: NewPlanCause?
    /// Por qué se añadió, o por qué hizo otro plan, si lo dijo.
    public internal(set) var reason: String?
    /// Lo gastado en él, si el motor dijo los totales con cada plan.
    public internal(set) var tokens: Int?
    public internal(set) var cost: Double?

    public var start: Double? { visits.first?.start }
    public var end: Double? { visits.last?.end }
    public var worked: Double { visits.reduce(0) { $0 + $1.worked } }
    public var waited: Double { visits.reduce(0) { $0 + $1.waits.reduce(0) { $0 + $1.end - $1.start } } }
    /// Lo que mejor cuenta el paso en pocas líneas: a qué llegó o, si no lo dijo, lo último que contó.
    public var says: String? { conclusion ?? notes.last?.text }

    init(id: Int, title: String, isDone: Bool = false, isAdded: Bool = false) {
        self.id = id
        self.title = title
        self.shortTitle = PathTitle.short(title)
        self.isDone = isDone
        self.isAdded = isAdded
    }
}

/// El agente volvió a un paso anterior: lo puso otra vez en curso o tocó un archivo que había dejado en él.
public struct PathReturn: Equatable, Sendable {
    public let from: Int
    public let to: Int
    /// Los archivos que volvió a tocar; vacío si lo que hizo fue ponerlo otra vez en curso.
    public internal(set) var files: [String]

    /// «volvió a carrito.py», «volvió a carrito.py y 2 más»; con el paso puesto en curso, «lo retomó».
    public var label: String {
        guard let first = files.first else { return "lo retomó" }
        let name = (first as NSString).lastPathComponent
        return "volvió a " + name + (files.count > 1 ? " y \(files.count - 1) más" : "")
    }
}

/// Lo gastado en la sesión hasta un momento (`totales` del fin de `update_plan`).
public struct SpentTotals: Equatable, Sendable {
    public var tokens: Int
    public var cost: Double?

    static func parse(_ value: Any?) -> SpentTotals? {
        guard let object = value as? [String: Any], let tokens = object["tokens"] as? Int else { return nil }
        return SpentTotals(tokens: tokens, cost: (object["coste"] as? NSNumber)?.doubleValue)
    }
}

/// Un archivo escrito por una llamada: la huella de la versión que había y la de la que dejó. «NEW» si no existía y
/// «DELETED» si lo borró.
public struct FileEdit: Equatable, Sendable {
    public static let new = "NEW"
    public static let deleted = "DELETED"

    public var path: String
    public var before: String
    public var after: String

    /// Los del resultado de `write_file`, `edit_file` o `apply_patch`. Se buscan en el texto y no en el JSON entero:
    /// el de un parche grande llega recortado, y cada archivo va completo por su lado.
    static func list(in output: String) -> [FileEdit] {
        guard output.contains("\"before\": ") else { return [] }
        return pattern.matches(in: output, range: NSRange(output.startIndex..., in: output)).compactMap { match in
            let parts = (1...3).compactMap { Range(match.range(at: $0), in: output).map { String(output[$0]) } }
            guard parts.count == 3 else { return nil }
            let path = (try? JSONDecoder().decode(String.self, from: Data(("\"" + parts[0] + "\"").utf8))) ?? parts[0]
            return FileEdit(path: path, before: parts[1], after: parts[2])
        }
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #""path": "((?:[^"\\]|\\.)+)", "before": "(\w+)", "after": "(\w+)""#)
}

/// El recorrido de una sesión: los pasos del plan del agente en el orden en que pasaron de verdad, no en el que los
/// planeó.
///
/// Sale de lo que la conversación ya guarda (`update_plan`, los mensajes del agente y las ediciones), así que vale
/// igual mientras trabaja y al abrir una sesión de hace meses. Aquí sólo va lo que hace falta siempre, para la miga de
/// pan; las órdenes, los fallos y los cambios de cada paso se leen cuando se piden (`StepDetail`).
public struct SessionPath: Equatable, Sendable {

    // MARK: - Propiedades

    public private(set) var steps: [PathStep] = []
    /// De un paso a otro anterior, en el orden en que pasó.
    public private(set) var returns: [PathReturn] = []
    /// El paso en curso, por su sitio en `steps`.
    public private(set) var current: Int?
    /// Cuántos planes ha hecho.
    public var plans: Int { steps.isEmpty ? 0 : 1 + steps.filter { $0.newPlan != nil }.count }
    /// Pasos que salieron del plan sin haber empezado.
    public private(set) var dropped: [String] = []

    /// Lo que le queda por empezar.
    public var pending: [String] { entries.filter { $0.status != .completed && $0.step == nil }.map(\.title) }
    /// Con un solo paso no hay camino que enseñar.
    public var isWorthShowing: Bool { steps.count + pending.count > 1 && !steps.isEmpty }

    /// El plan de ahora, y a qué paso del recorrido corresponde cada línea que ya se empezó.
    private var entries: [Entry] = []
    private var isUnderway = false
    private var nextCause: NewPlanCause?
    private var spoke = false
    private var compacted = false
    private var spent: SpentTotals?
    /// Cuántas veces se ha puesto un paso en curso, y en cuál estuvo la última.
    private var visits = 0
    private var last: Int?
    private var touched: [String: Touch] = [:]
    /// Hasta cuándo está contado el tiempo: la hora de lo último que pasó.
    public private(set) var clock = 0.0
    private var turn: String?
    /// Los permisos que esperan respuesta, con su hora.
    private var asking: [String: Double] = [:]

    private struct Entry: Equatable, Sendable {
        var title: String
        var status: PlanStep.Status
        var step: Int?
        var isAdded = false
    }

    private struct Touch: Equatable, Sendable {
        var visit: Int
        var step: Int
    }

    public init() {}

    // MARK: - Métodos públicos

    /// Los pasos a los que volvió desde `step`.
    public func returns(from step: Int) -> [PathReturn] { returns.filter { $0.from == step } }

    /// El paso que empieza en ese elemento de la conversación.
    public func step(openedAt item: Int) -> PathStep? {
        steps.first { $0.visits.contains { $0.item == item } }
    }

    // MARK: - Lo que va pasando

    /// Pasa el tiempo hasta `time`. La pausa entre un turno y el siguiente no es trabajo, ni lo que se espera un
    /// permiso. `isMessage`: es un mensaje tuyo, que en las sesiones sin `turno` es lo único que separa dos turnos.
    mutating func tick(_ time: Double, turn: String? = nil, isMessage: Bool = false) {
        guard time > 0 else { return }
        let isPause = turn.map { self.turn != nil && $0 != self.turn } ?? isMessage
        if let current, clock > 0, time > clock, !isPause, asking.isEmpty, let visit = steps[current].visits.indices.last {
            steps[current].visits[visit].worked += time - clock
        }
        clock = max(clock, time)
        if let turn { self.turn = turn }
    }

    mutating func ask(_ id: String, at time: Double) {
        tick(time)
        asking[id] = time
    }

    /// Respondiste, o ya no hace falta.
    mutating func answer(_ id: String, at time: Double) {
        tick(time)
        guard let asked = asking.removeValue(forKey: id), time > asked, let current,
              let visit = steps[current].visits.indices.last else { return }
        steps[current].visits[visit].waits.append(PathWait(start: max(asked, steps[current].visits[visit].start), end: time))
    }

    /// Acabó el turno: lo que se preguntaba ya no espera a nadie.
    mutating func stopAsking() { asking = [:] }

    mutating func hearUser() { spoke = true }
    mutating func compact() { compacted = true }

    mutating func hearAgent(_ text: String, at time: Double) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let current, !text.isEmpty else { return }
        steps[current].notes.append(PathNote(time: time, text: text))
    }

    /// Volver a un archivo de otro paso es volver a ese paso, si entre los dos hubo alguno que no lo tocó. Seguir con
    /// el mismo archivo en el paso siguiente es sólo seguir.
    mutating func edit(_ edits: [FileEdit]) {
        guard let current else { return }
        for edit in edits where edit.before != edit.after {
            if let before = touched[edit.path], before.visit < visits - 1 { goBack(to: before.step, file: edit.path) }
            touched[edit.path] = Touch(visit: visits, step: current)
        }
    }

    /// El agente mandó su plan. Devuelve si puso en curso un paso: a partir de aquí la conversación es de ése.
    mutating func follow(_ plan: Plan, event: Int, at time: Double, spent totals: SpentTotals? = nil) -> Bool {
        guard !plan.steps.isEmpty else { return false }
        charge(totals)
        let time = time > 0 ? time : clock
        let before = entries, left = current
        let kept = Self.match(plan.steps, with: before)
        defer { (spoke, compacted) = (false, false) }
        if kept == nil, isUnderway {
            nextCause = spoke ? .message : compacted ? .compaction : .other
            isUnderway = false
        }
        let isGrowing = isUnderway
        let known = Set((kept ?? []).compactMap { $0 })
        dropped += before.indices.filter { !known.contains($0) && before[$0].step == nil && before[$0].status != .completed }
            .map { before[$0].title }
        entries = plan.steps.enumerated().map { index, step in
            guard let old = kept?[index] else {
                return Entry(title: PathTitle.clean(step.text), status: step.status, isAdded: isGrowing)
            }
            var entry = before[old]
            (entry.title, entry.status) = (PathTitle.clean(step.text), step.status)
            return entry
        }
        for entry in entries {
            guard let step = entry.step else { continue }
            if steps[step].title != entry.title { steps[step].title = entry.title }
            // Al que se reabre se le quita más abajo, cuando ya se sabe que se volvió a él.
            if entry.status == .completed { steps[step].isDone = true }
        }
        let goingOn = entries.firstIndex { $0.status == .inProgress }
        var explanation = plan.explanation
        if let left, goingOn.map({ entries[$0].step != left }) ?? true {
            close(left, event: event, at: time, saying: &explanation)
        }
        for index in entries.indices where entries[index].status == .completed && entries[index].step == nil {
            entries[index].step = add(entries[index], isDone: true, because: plan.explanation, telling: &explanation)
        }
        for entry in entries where entry.status == .pending {
            if let step = entry.step { steps[step].isDone = false }
        }
        guard let goingOn, current == nil else {
            tell(explanation, in: current ?? left, at: time)
            return false
        }
        let step = entries[goingOn].step ?? add(entries[goingOn], isDone: false, because: plan.explanation,
                                                telling: &explanation)
        entries[goingOn].step = step
        current = step
        goBack(to: step, from: last)
        visits += 1
        last = step
        steps[step].isDone = false
        steps[step].visits.append(PathVisit(item: 0, opened: event, start: time))
        tell(explanation, in: step, at: time)
        return true
    }

    /// Dónde empieza en la conversación el paso que se acaba de abrir.
    mutating func place(at item: Int) {
        guard let current, let visit = steps[current].visits.indices.last else { return }
        steps[current].visits[visit].item = item
    }

    // MARK: - Métodos privados

    private mutating func charge(_ totals: SpentTotals?) {
        guard let totals else { return }
        if let spent, let current {
            steps[current].tokens = (steps[current].tokens ?? 0) + max(0, totals.tokens - spent.tokens)
            if let now = totals.cost {
                steps[current].cost = (steps[current].cost ?? 0) + max(0, now - (spent.cost ?? 0))
            }
        }
        spent = totals
    }

    private mutating func close(_ step: Int, event: Int, at time: Double, saying explanation: inout String?) {
        if let visit = steps[step].visits.indices.last {
            steps[step].visits[visit].closed = event
            steps[step].visits[visit].end = time
        }
        current = nil
        guard steps[step].isDone, let said = explanation else { return }
        // Al acabarlo por segunda vez, a lo que llegó la primera sigue ahí, entre lo que contó.
        if let first = steps[step].conclusion { steps[step].notes.append(PathNote(time: time, text: first)) }
        steps[step].conclusion = said
        explanation = nil
    }

    private mutating func add(_ entry: Entry, isDone: Bool, because reason: String?, telling explanation: inout String?) -> Int {
        var step = PathStep(id: steps.count, title: entry.title, isDone: isDone, isAdded: entry.isAdded)
        step.newPlan = nextCause
        if step.newPlan != nil || step.isAdded {
            step.reason = reason
            explanation = nil
        }
        nextCause = nil
        isUnderway = true
        steps.append(step)
        return step.id
    }

    private mutating func tell(_ text: String?, in step: Int?, at time: Double) {
        guard let text, let step else { return }
        steps[step].notes.append(PathNote(time: time, text: text))
    }

    /// Seguir hacia delante, aunque sea a un paso que se dejó a medias, no es volver.
    private mutating func goBack(to step: Int, from: Int? = nil, file: String? = nil) {
        guard let origin = from ?? current, step < origin else { return }
        let files = file.map { [$0] } ?? []
        if let index = returns.firstIndex(where: { $0.from == origin && $0.to == step && $0.files.isEmpty == files.isEmpty }) {
            returns[index].files += files.filter { !returns[index].files.contains($0) }
        } else {
            returns.append(PathReturn(from: origin, to: step, files: files))
        }
    }

    /// A qué línea del plan anterior corresponde cada una del nuevo; nil si es otro plan.
    ///
    /// El agente reescribe a veces un paso que aún no ha terminado («Revisar el carrito» → «Revisar el carrito en
    /// serie»): con la mitad de las palabras iguales es el mismo.
    private static func match(_ plan: [PlanStep], with old: [Entry]) -> [Int?]? {
        guard !old.isEmpty else { return [Int?](repeating: nil, count: plan.count) }
        var free = Set(old.indices)
        var found = plan.map { step -> Int? in
            let title = PathTitle.clean(step.text)
            guard let same = old.indices.first(where: { free.contains($0) && old[$0].title == title }) else { return nil }
            free.remove(same)
            return same
        }
        // Con el plan acabado, un «Probar» que vuelve a salir sin hacer es de otro encargo; si no trae nada nuevo, es el
        // mismo plan, que se reabre.
        let isFinished = old.allSatisfy { $0.status == .completed }
        var isSame = !found.contains(nil) || zip(found, plan).contains {
            $0 != nil && (!isFinished || $1.status == .completed)
        }
        let rewritten = plan.indices.filter { found[$0] == nil }.flatMap { new in
            free.filter { old[$0].status != .completed || plan[new].status == .completed }
                .map { (new: new, old: $0, score: PathTitle.likeness(plan[new].text, old[$0].title)) }
        }
        for pair in rewritten.filter({ $0.score >= 0.5 }).sorted(by: { ($0.score, $1.old, $1.new) > ($1.score, $0.old, $0.new) })
        where found[pair.new] == nil && free.contains(pair.old) {
            found[pair.new] = pair.old
            free.remove(pair.old)
            if old[pair.old].status == .inProgress { isSame = true }
        }
        return isSame ? found : nil
    }
}

/// Los títulos de los pasos: cortos para la miga de pan, y si dos dicen lo mismo con otras palabras.
enum PathTitle {
    /// Lo que cabe sin que la miga de pan sean dos pasos.
    static let limit = 34
    private static let shortest = 12
    private static let clause = try! NSRegularExpression(
        pattern: #"[,;:](?=\s|$)| (?:y|con|mediante|para|and|with|using|so) "#)
    private static let complement = try! NSRegularExpression(
        pattern: #" (?:de la|del|de los|de las|en|of the|in the|on the) "#)
    private static let ignored: Set<String> = ["con", "las", "los", "del", "por", "para", "una", "que", "the", "and",
                                               "for", "with", "sus", "sin", "mas"]

    /// En una línea y sin las marcas de Markdown, que en un título se verían tal cual.
    static func clean(_ title: String) -> String {
        title.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Hasta la primera coma o enlace, si ya dice bastante; el complemento («de la», «en») sólo si sigue largo.
    static func short(_ title: String) -> String {
        let main = cut(title, at: clause)
        return main.count > limit ? cut(main, at: complement) : main
    }

    /// De 0 a 1, cuántas palabras comparten.
    static func likeness(_ one: String, _ other: String) -> Double {
        var rest = words(other)
        let mine = words(one), total = mine.count + rest.count
        guard total > 0 else { return 0 }
        let shared = mine.filter { word in
            guard let index = rest.firstIndex(of: word) else { return false }
            rest.remove(at: index)
            return true
        }.count
        return 2 * Double(shared) / Double(total)
    }

    private static func words(_ title: String) -> [String] {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { ($0.count > 2 || Int($0) != nil) && !ignored.contains($0) }
    }

    private static func cut(_ title: String, at pattern: NSRegularExpression) -> String {
        for match in pattern.matches(in: title, range: NSRange(title.startIndex..., in: title)) {
            guard let range = Range(match.range, in: title) else { continue }
            if title.distance(from: title.startIndex, to: range.lowerBound) >= shortest {
                return String(title[..<range.lowerBound])
            }
        }
        return title
    }
}

extension Plan {
    /// El plan del resultado de `update_plan`: la explicación, si la hay, y una línea por paso («[x] Leer el código»).
    /// Es lo único que queda de él en una sesión guardada.
    init?(output: String) {
        guard let start = output.firstIndex(of: "\n"),
              let object = try? JSONSerialization.jsonObject(with: Data(output[start...].utf8)) as? [String: Any],
              let text = object["plan"] as? String else { return nil }
        let marks: [String: PlanStep.Status] = ["[x] ": .completed, "[>] ": .inProgress, "[ ] ": .pending]
        var steps: [PlanStep] = [], explanation: [Substring] = []
        for line in text.split(separator: "\n") {
            if let status = marks[String(line.prefix(4))] {
                steps.append(PlanStep(String(line.dropFirst(4)), status))
            } else if steps.isEmpty {
                explanation.append(line)
            } else {
                steps[steps.count - 1].text += " " + line
            }
        }
        guard !steps.isEmpty else { return nil }
        let said = explanation.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(steps: steps, explanation: said.isEmpty ? nil : said)
    }
}
