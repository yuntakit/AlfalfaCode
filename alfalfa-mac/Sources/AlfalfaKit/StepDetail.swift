import Foundation

/// Algo que falló en un paso. Lo mismo varias veces es uno, con su cuenta.
public struct StepFailure: Equatable, Identifiable, Sendable {
    /// El de la primera llamada que falló así.
    public let id: Int
    /// Lo que intentaba; nil si el motivo ya lo dice todo.
    public let what: String?
    public let reason: String?
    public let exitCode: Int?
    public internal(set) var count = 1
    /// Lo mismo, intentado después en el paso, salió bien.
    public internal(set) var isFixed = false
}

/// Un archivo que el agente escribió en un paso.
public struct StepFile: Equatable, Identifiable, Sendable {
    public let path: String
    public let edits: Int
    /// No existía antes del paso, o el paso lo borró.
    public let isNew: Bool
    public let isDeleted: Bool
    /// Lo que cambió de principio a fin del paso, no la suma de sus ediciones; nil si no se guardaron las dos versiones.
    public let diff: DiffFile?

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    /// Las líneas que cambiaron, con el nombre con el que se enseña: la ruta de uno temporal es larguísima y no dice nada.
    public var shownDiff: DiffFile? {
        guard var diff, !diff.lines.isEmpty else { return nil }
        if isTemporary { diff.path = name }
        return diff
    }
    /// De los que el agente escribe para él (guiones, pruebas sueltas) y no quedan en el proyecto.
    public var isTemporary: Bool { path.contains("/alfalfa-tmp-") }
}

/// Una imagen que el agente miró o creó.
public struct StepImage: Equatable, Identifiable, Sendable {
    public let path: String
    public internal(set) var looks = 0
    /// Las veces que la miró sin que le contestaran.
    public internal(set) var unanswered = 0
    public internal(set) var isCreated = false

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
}

/// En qué se fue parte del tiempo.
public struct StepShare: Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case thinking = "Pensar"
        case commands = "Órdenes y pruebas"
        case waiting = "Esperar a una orden"
        case images = "Imágenes"
        case web = "Web y navegador"
        case agents = "Subagentes"
        case files = "Leer y editar"

        init(_ call: ToolCall) {
            switch call.kind {
            case _ where call.name == "command_status": self = .waiting
            case _ where call.name == "generate_image": self = .images
            case .command: self = .commands
            case .image: self = .images
            case .web, .browser, .app: self = .web
            case .agent: self = .agents
            case .read, .list, .search, .edit, .plan, .tools, .other: self = .files
            }
        }
    }

    public let kind: Kind
    public let seconds: Double
    public var id: Kind { kind }

    /// Lo de varios pasos, junto.
    public static func total(_ steps: [StepDetail]) -> [StepShare] {
        let all = steps.flatMap(\.time)
        return Kind.allCases.map { kind in
            StepShare(kind: kind, seconds: all.filter { $0.kind == kind }.reduce(0) { $0 + $1.seconds })
        }.filter { $0.seconds >= 1 }.sorted { $0.seconds > $1.seconds }
    }
}

/// Lo que pasó en un paso: qué ejecutó, qué falló, qué archivos cambió, qué imágenes miró y en qué se fue el tiempo.
///
/// Lee la salida de cada llamada y compara archivos, así que se hace al pedirlo y fuera del hilo principal.
public struct StepDetail: Equatable, Sendable {

    // MARK: - Propiedades

    public internal(set) var actions = 0
    /// «Ejecutó 3 comandos, leyó 2 archivos», para el paso que no contó nada.
    public internal(set) var summary = ""
    /// Las órdenes, con el resultado del final aunque siguieran en segundo plano.
    public internal(set) var commands: [ToolCall] = []
    public internal(set) var failures: [StepFailure] = []
    /// Las llamadas que AlfalfaCode no dejó repetir: el agente daba vueltas, pero no falló nada.
    public internal(set) var repeats = 0
    public internal(set) var files: [StepFile] = []
    public internal(set) var images: [StepImage] = []
    public internal(set) var agents: [ToolCall] = []
    public internal(set) var time: [StepShare] = []

    public var failureCount: Int { failures.reduce(0) { $0 + $1.count } }
    /// Las líneas que cambió en el proyecto: las de sus guiones de usar y tirar no cuentan.
    public var added: Int { own.reduce(0) { $0 + ($1.diff?.added ?? 0) } }
    public var removed: Int { own.reduce(0) { $0 + ($1.diff?.removed ?? 0) } }
    private var own: [StepFile] { files.filter { !$0.isTemporary } }

    // MARK: - Inicializadores

    public init() {}

    /// `items`: la conversación entera. Sin `copies` no se sabe qué líneas cambiaron.
    public init(_ step: PathStep, in items: [TimelineItem], copies: SessionCopies? = nil) {
        let work = step.visits.map { StepWork($0, in: items) }
        let calls = work.flatMap(\.calls)
        actions = calls.count
        summary = ToolCalls.summary(calls)
        commands = Self.settled(calls)
        agents = calls.filter { $0.name == "spawn_agent" }
        (failures, repeats) = Self.failures(calls)
        files = Self.files(work.map(\.edits), copies)
        images = Self.images(calls)
        time = Self.time(calls, step)
    }

    // MARK: - Métodos públicos

    /// Los archivos que tocó la sesión entera, comparando cómo estaban al empezar y cómo quedaron.
    public static func outcome(of items: [TimelineItem], copies: SessionCopies?) -> [StepFile] {
        let edits = items.flatMap { item -> [FileEdit] in
            if case let .events(_, events) = item { return events.flatMap(\.fileEdits) }
            return []
        }
        return files([edits], copies)
    }

    // MARK: - Órdenes

    /// Una orden que pasa a segundo plano acaba en otra llamada (`command_status`): de ahí salen su final y lo que tardó.
    private static func settled(_ calls: [ToolCall]) -> [ToolCall] {
        var commands: [ToolCall] = []
        for call in calls {
            if call.kind == .command { commands.append(call) }
            guard call.name == "command_status", let process = call.process, !process.isAlive,
                  let index = commands.lastIndex(where: { $0.process?.id == process.id && $0.process?.isAlive == true })
            else { continue }
            commands[index].process = process
            commands[index].endTime = call.endTime
            commands[index].exitCode = call.exitCode
            commands[index].failed = call.failed
            commands[index].output = [commands[index].output, process.output].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return commands
    }

    // MARK: - Fallos

    private static func failures(_ calls: [ToolCall]) -> (failures: [StepFailure], repeats: Int) {
        var failures: [StepFailure] = [], repeats = 0
        /// Qué intentaba cada fallo, y cuándo salió bien por última vez cada cosa.
        var attempts: [(failure: Int, key: String, call: Int)] = []
        var worked: [String: Int] = [:]
        var started: [String: ToolCall] = [:]
        var reported: Set<String> = []
        for call in calls {
            // El final de una orden en segundo plano llega al preguntar por ella: es de la orden, no de la pregunta.
            var origin = call
            if let process = call.process {
                if call.kind == .command { started[process.id] = call } else { origin = started[process.id] ?? call }
            }
            let key = attempt(origin)
            guard call.failed, !call.interrupted else {
                if call.finished, !call.interrupted, call.process?.isAlive != true { worked[key] = call.id }
                continue
            }
            if call.output?.hasPrefix(repeatedNotice) == true {
                repeats += 1
                continue
            }
            // Cada pregunta por una orden que ya falló vuelve a decir que falló.
            if let process = call.process, !reported.insert(process.id).inserted { continue }
            let isCommand = call.exitCode != nil && (call.kind == .command || call.process != nil)
            let reason = isCommand ? lastLine(of: call.kind == .command ? [call.output] : [call.process?.output, origin.output])
                : firstSentence(call.output)
            // «No se encontraron las líneas en carrito.py» ya dice qué se intentaba; «Se esperaba un directorio», no.
            let file = call.target.map { ($0 as NSString).lastPathComponent }
            let saysItAll = !isCommand && file.map { reason?.contains($0) == true } ?? false
            let what = saysItAll ? nil : origin.description
            let exitCode = isCommand ? call.exitCode : nil
            let known = failures.firstIndex { $0.what == what && $0.reason == reason && $0.exitCode == exitCode }
            attempts.append((known ?? failures.count, key, call.id))
            if let known {
                failures[known].count += 1
            } else {
                failures.append(StepFailure(id: call.id, what: what, reason: reason, exitCode: exitCode))
            }
        }
        for attempt in attempts where worked[attempt.key].map({ $0 > attempt.call }) ?? false {
            failures[attempt.failure].isFixed = true
        }
        return (failures, repeats)
    }

    /// El aviso del motor al frenar una llamada repetida (`AVISO_DE_BUCLE`).
    private static let repeatedNotice = "Esta misma llamada ya se repitió"

    /// Lo que se intentaba, para saber si después salió: la misma orden, o la misma clase de acción sobre lo mismo. En una
    /// orden no cuentan las carpetas: un guion se vuelve a lanzar desde otra temporal.
    private static func attempt(_ call: ToolCall) -> String {
        if let command = call.command {
            return "$" + command.split(separator: " ").map { ($0 as NSString).lastPathComponent }.joined(separator: " ")
        }
        let action = call.kind == .edit ? "edit" : call.name
        return action + " " + (call.target ?? call.targets.joined(separator: " "))
    }

    /// Lo último que escribió una orden suele ser el motivo («AssertionError: …», «2 failed»). De una salida recortada
    /// falta justo eso.
    private static func lastLine(of outputs: [String?]) -> String? {
        outputs.lazy.compactMap { output in
            output?.split(whereSeparator: \.isNewline).last { $0.contains { !$0.isWhitespace } }
        }.first.map { TextPreview.line($0.trimmingCharacters(in: .whitespaces), limit: 170) }.flatMap { $0 == "…" ? nil : $0 }
    }

    /// De un error del motor basta la primera frase, y de una ruta, el nombre.
    private static func firstSentence(_ output: String?) -> String? {
        guard let text = output?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let end = text.range(of: #"[.:]\s|\n"#, options: .regularExpression)
        let sentence = String(text[..<(end?.lowerBound ?? text.endIndex)])
            .replacingOccurrences(of: #"\S*/([\w.-]+)"#, with: "$1", options: .regularExpression)
        return TextPreview.line(sentence, limit: 170)
    }

    // MARK: - Archivos

    /// `visits`: las ediciones de cada vez que se estuvo en el paso. Se compara el principio y el final de cada una: lo que
    /// otro paso cambió entre dos visitas no es de éste.
    private static func files(_ visits: [[FileEdit]], _ copies: SessionCopies?) -> [StepFile] {
        var paths: [String] = []
        var edits: [String: [[FileEdit]]] = [:]
        for visit in visits {
            let real = visit.filter { $0.before != $0.after }
            for edit in real where !paths.contains(edit.path) { paths.append(edit.path) }
            for (path, list) in Dictionary(grouping: real, by: \.path) { edits[path, default: []].append(list) }
        }
        return paths.compactMap { path in
            guard let visits = edits[path], let first = visits.first?.first, let last = visits.last?.last else { return nil }
            let isNew = first.before == FileEdit.new
            let diffs = visits.map { list -> DiffFile? in
                guard let before = copies?.text(list[0].before, of: path),
                      let after = copies?.text(list[list.count - 1].after, of: path) else { return nil }
                return LineDiff.file(path, from: Redactor.clean(before), to: Redactor.clean(after), isNew: isNew)
            }
            var diff = diffs.contains(where: { $0 == nil }) ? nil : diffs.compactMap { $0 }.reduce(DiffFile(path: path, isNew: isNew)) {
                var sum = $0
                sum.added += $1.added
                sum.removed += $1.removed
                sum.lines += $1.lines.map { DiffLine(id: sum.lines.count + $0.id, kind: $0.kind, text: $0.text) }
                return sum
            }
            if PrivateFile.matches(path) { diff?.lines = [DiffLine(id: 0, kind: .meta, text: PrivateFile.notice)] }
            return StepFile(path: path, edits: visits.reduce(0) { $0 + $1.count }, isNew: isNew,
                            isDeleted: last.after == FileEdit.deleted, diff: diff)
        }
    }

    // MARK: - Imágenes

    private static func images(_ calls: [ToolCall]) -> [StepImage] {
        var images: [StepImage] = []
        for call in calls where call.kind == .image || call.name == "generate_image" {
            guard let path = call.target else { continue }
            let index = images.firstIndex { $0.path == path } ?? images.count
            if index == images.count { images.append(StepImage(path: path)) }
            if call.kind == .image {
                images[index].looks += 1
                if call.failed { images[index].unanswered += 1 }
            } else if !call.failed {
                images[index].isCreated = true
            }
        }
        return images
    }

    // MARK: - Tiempo

    /// Lo que no tenía ninguna llamada en marcha, el agente pensaba o escribía. Lo que esperó tu permiso no es de nadie.
    private static func time(_ calls: [ToolCall], _ step: PathStep) -> [StepShare] {
        let waits = step.visits.flatMap(\.waits)
        var spent: [StepShare.Kind: Double] = [:]
        var spans: [ClosedRange<Double>] = []
        for call in calls {
            guard let start = call.startTime, let end = call.endTime, end > start else { continue }
            let waited = waits.reduce(0) { $0 + max(0, min(end, $1.end) - max(start, $1.start)) }
            spent[StepShare.Kind(call), default: 0] += max(0, end - start - waited)
            spans.append(start...end)
        }
        // Dos llamadas a la vez no duran el doble: se reparten el tiempo en que hubo alguna.
        var busy = 0.0, until = -Double.infinity
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            busy += max(0, span.upperBound - max(span.lowerBound, until))
            until = max(until, span.upperBound)
        }
        busy = min(step.worked, max(0, busy - waits.reduce(0) { $0 + $1.end - $1.start }))
        let total = spent.values.reduce(0, +)
        var shares = [StepShare(kind: .thinking, seconds: step.worked - busy)]
        if total > 0 { shares += spent.map { StepShare(kind: $0.key, seconds: $0.value * busy / total) } }
        return shares.filter { $0.seconds >= 1 }.sorted { $0.seconds > $1.seconds }
    }
}

/// Lo que hizo el agente durante una visita a un paso, sin el propio plan ni el cierre del turno.
private struct StepWork {
    var calls: [ToolCall] = []
    var edits: [FileEdit] = []

    init(_ visit: PathVisit, in items: [TimelineItem]) {
        guard let start = items.firstIndex(where: { $0.id == visit.item }) else { return }
        for item in items[start...] {
            guard case let .events(_, events) = item else { continue }
            if let closed = visit.closed, let first = events.first, first.id > closed { break }
            // Sin nada suyo no se lee el grupo: sus salidas pueden ser megabytes de otro paso.
            guard events.contains(where: { visit.contains($0.id) && $0.toolInfo.map { $0.name != "update_plan" } ?? false })
            else { continue }
            // El resultado que llega tarde lleva un id posterior: manda el del inicio de su llamada.
            calls += ToolCalls.calls(from: events).filter {
                visit.contains($0.id) && $0.kind != .plan && $0.name != "wrap_up"
            }
            edits += events.filter { visit.contains($0.id) }.flatMap(\.fileEdits)
        }
    }
}

private extension ToolEvent {
    var fileEdits: [FileEdit] {
        guard let info = toolInfo, info.phase == .end, !info.failed, ToolKind(tool: info.name) == .edit else { return [] }
        return FileEdit.list(in: text)
    }
}
