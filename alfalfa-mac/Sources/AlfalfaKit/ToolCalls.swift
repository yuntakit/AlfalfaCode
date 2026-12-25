import Foundation

/// Los errores y avisos nuevos que vio un servidor de lenguaje tras una edición (`diagnosticos`
/// del fin de `write_file`, `edit_file` o `apply_patch`). Orientan; no son una comprobación.
public struct EditDiagnostics: Equatable, Sendable {
    public var errors: Int
    public var warnings: Int
    /// Algún servidor no contestó a tiempo: puede haber más.
    public var incomplete: Bool

    /// «2 errores · 1 aviso» para la fila, con «incompleto» si algún servidor no contestó;
    /// nil si no hay nada nuevo y todo contestó.
    public var label: String? {
        var parts: [String] = []
        if errors > 0 { parts.append("\(errors) \(errors == 1 ? "error" : "errores")") }
        if warnings > 0 { parts.append("\(warnings) \(warnings == 1 ? "aviso" : "avisos")") }
        if incomplete { parts.append(parts.isEmpty ? "diagnósticos incompletos" : "incompleto") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public init(errors: Int = 0, warnings: Int = 0, incomplete: Bool = false) {
        self.errors = errors
        self.warnings = warnings
        self.incomplete = incomplete
    }

    static func parse(_ value: Any?) -> EditDiagnostics? {
        guard let object = value as? [String: Any] else { return nil }
        func count(_ key: String) -> Int { max(0, object[key] as? Int ?? 0) }
        return EditDiagnostics(errors: count("errores"), warnings: count("avisos"),
                               incomplete: object["incompleto"] as? Bool ?? false)
    }
}

/// Datos de una llamada a herramienta que manda el motor en `herramienta` del evento:
/// su nombre, si abre o cierra la llamada y, al abrir, qué hace dicho para la persona.
public struct ToolInfo: Equatable, Sendable {
    public enum Phase: String, Sendable { case start = "inicio", end = "fin" }

    public var name: String
    public var phase: Phase
    /// «Buscar dónde se guarda session.json»: el `description` de la orden o el generado.
    public var description: String?
    /// La misma frase en gerundio para la fila viva («Buscando dónde…», `en_curso`); nil en
    /// motores anteriores.
    public var ongoing: String?
    /// La orden tal cual («git status --short»), sólo en `run_command` y `run_checks`.
    public var command: String?
    public var cwd: String?
    /// El archivo o la página de la llamada (`objetivo`).
    public var target: String?
    /// Los archivos de un parche (`objetivos`).
    public var targets: [String]
    public var exitCode: Int?
    public var failed: Bool
    /// Cómo clasificó el motor el resultado (`clasificacion.disposition`): «pass» o «failure».
    /// Manda sobre el código de salida: `rg` sin coincidencias esperadas sale con 1 y no falla.
    public var disposition: String?
    /// Cierre que pone la app cuando el turno acabó sin que llegara el resultado.
    public var interrupted: Bool
    /// Lo que vio el servidor de lenguaje tras una edición.
    public var diagnostics: EditDiagnostics?
    /// Lo gastado en la sesión hasta aquí (`totales`): sólo va con cada plan. nil en motores anteriores.
    public var spent: SpentTotals?

    /// Si el resultado es un fallo, sin leer su salida. La clasificación del motor manda: un código distinto de 0
    /// esperado no lo es.
    var saysItFailed: Bool {
        failed || (disposition.map { $0 == "failure" } ?? (exitCode ?? 0 != 0))
    }

    public init(name: String, phase: Phase, description: String? = nil, command: String? = nil, cwd: String? = nil,
                target: String? = nil, targets: [String] = [], exitCode: Int? = nil, failed: Bool = false,
                disposition: String? = nil, interrupted: Bool = false, diagnostics: EditDiagnostics? = nil) {
        self.name = name
        self.phase = phase
        self.description = description
        self.command = command
        self.cwd = cwd
        self.target = target
        self.targets = targets
        self.exitCode = exitCode
        self.failed = failed
        self.disposition = disposition
        self.interrupted = interrupted
        self.diagnostics = diagnostics
    }

    /// Lee `herramienta`; nil si falta o no tiene nombre y fase.
    public static func parse(_ value: Any?) -> ToolInfo? {
        guard var info = parseFields(value) else { return nil }
        if let ongoing = ((value as? [String: Any])?["en_curso"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !ongoing.isEmpty {
            info.ongoing = TextPreview.line(ongoing)
        }
        info.spent = SpentTotals.parse((value as? [String: Any])?["totales"])
        return info
    }

    private static func parseFields(_ value: Any?) -> ToolInfo? {
        guard let object = value as? [String: Any], let name = object["nombre"] as? String, !name.isEmpty,
              let phase = (object["fase"] as? String).flatMap(Phase.init(rawValue:)) else { return nil }
        func text(_ key: String) -> String? {
            guard let value = object[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let targets = (object["objetivos"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
        let disposition = (object["clasificacion"] as? [String: Any])?["disposition"] as? String
        return ToolInfo(name: name, phase: phase, description: text("descripcion"), command: text("orden"),
                        cwd: text("cwd"), target: text("objetivo"), targets: targets,
                        exitCode: object["codigo"] as? Int, failed: object["error"] as? Bool ?? false,
                        disposition: disposition, diagnostics: EditDiagnostics.parse(object["diagnosticos"]))
    }

    /// Fin que pone la app a una llamada que se quedó sin resultado (turno cortado, proceso caído).
    public static func interruption(of name: String) -> ToolInfo {
        ToolInfo(name: name, phase: .end, failed: true, interrupted: true)
    }
}

/// Clase de herramienta, para el resumen del grupo («Ejecutó 3 comandos, leyó 2 archivos»).
public enum ToolKind: Equatable, Sendable {
    case command, read, list, search, edit, web, image, app, browser, agent, plan, tools, other

    public init(tool name: String) {
        switch name {
        case "run_command", "run_checks": self = .command
        case "read_file": self = .read
        case "list_files": self = .list
        case "search": self = .search
        case "write_file", "edit_file", "apply_patch": self = .edit
        case "web_search", "read_web": self = .web
        case "inspect_image": self = .image
        case "app_list", "app_state", "app_action": self = .app
        case _ where name.hasPrefix("browser_"): self = .browser
        case "delegate_antigravity", "delegate_copilot", "spawn_agent", "wait_agent", "send_input", "close_agent", "list_agents": self = .agent
        case "update_plan": self = .plan
        case "buscar_herramientas": self = .tools
        default: self = .other
        }
    }
}

extension ToolKind {
    /// El resumen cuenta archivos distintos («leyó 2 archivos») y no llamadas.
    var countsTargets: Bool {
        switch self {
        case .read, .list, .edit, .image: return true
        default: return false
        }
    }

    /// «2 ediciones», para contar las que fallaron.
    func counted(_ count: Int) -> String {
        let names: (one: String, many: String)
        switch self {
        case .command: names = ("comando", "comandos")
        case .read: names = ("lectura", "lecturas")
        case .search: names = ("búsqueda", "búsquedas")
        case .edit: names = ("edición", "ediciones")
        case .web: names = ("consulta web", "consultas web")
        case .browser: names = ("paso en el navegador", "pasos en el navegador")
        case .agent: names = ("paso con subagentes", "pasos con subagentes")
        case .list, .image, .app, .plan, .tools, .other: names = ("acción", "acciones")
        }
        return "\(count) " + (count == 1 ? names.one : names.many)
    }
}

/// Una llamada a herramienta: su inicio y, cuando llega, su resultado.
public struct ToolCall: Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var kind: ToolKind
    /// Lo que enseña la fila: la descripción del motor o un texto de respaldo.
    public var description: String
    /// Lo que dice la fila viva mientras corre («Leyendo runtime.py»); nil en motores anteriores.
    public var ongoing: String?
    /// Horas del inicio y del resultado (segundos desde 1970), de los eventos; nil si no se saben.
    public var startTime: Double?
    public var endTime: Double?
    /// La orden de terminal, para el bloque con `$`.
    public var command: String?
    /// La llamada tal como la pidió el modelo, para las herramientas que no son órdenes.
    public var request: String?
    /// Archivo o página a la que se refiere, para no contar dos veces el mismo al resumir.
    public var target: String?
    /// Todos los archivos que toca (los de un parche); vacío si no se sabe.
    public var targets: [String] = []
    public var output: String?
    public var exitCode: Int?
    public var failed = false
    public var finished = false
    /// El turno acabó sin que llegara su resultado.
    public var interrupted = false
    /// Errores y avisos nuevos tras una edición, según el servidor de lenguaje.
    public var diagnostics: EditDiagnostics?
    /// La orden en segundo plano de la que habla: la que pasó a serlo o la que mira `command_status`.
    public var process: ProcessReport?
}

/// Cómo iba una orden en segundo plano al preguntar por ella.
public struct ProcessReport: Equatable, Sendable {
    public var id: String
    public var isAlive: Bool
    /// Lo que había escrito desde la última vez que se miró.
    public var output: String
}

/// Una fila del grupo: una llamada o un aviso del sistema entre llamadas.
public enum WorkEntry: Equatable, Identifiable, Sendable {
    case call(ToolCall)
    case note(ToolEvent)

    public var id: Int {
        switch self {
        case let .call(call): return call.id
        case let .note(event): return event.id
        }
    }
}

/// Las filas de un grupo que crece mientras el agente trabaja: cada paso nuevo se añade a lo ya leído,
/// en vez de volver a interpretar todas las salidas anteriores.
public struct WorkEntries: Sendable {
    public private(set) var entries: [WorkEntry] = []
    private var read: [ToolEvent] = []

    public init() {}

    public mutating func update(with events: [ToolEvent]) {
        if events.count < read.count || !events.starts(with: read) {
            entries = []
            read = []
        }
        for event in events.dropFirst(read.count) { ToolCalls.add(event, to: &entries) }
        read = events
    }
}

public enum ToolCalls {
    /// Hasta dónde se enseña la salida de una llamada; el resto queda en la sesión.
    public static let outputLimit = 20000

    /// Junta cada inicio con su resultado. Las herramientas corren una tras otra, así que un
    /// resultado cierra la última llamada abierta con su nombre; uno sin inicio (sesiones
    /// antiguas, operaciones heredadas) es una llamada ya terminada.
    ///
    /// Lee el JSON de cada salida: para un grupo que sigue creciendo, `WorkEntries`; para saber
    /// sólo qué está abierto o qué decir del grupo plegado, `running`, `open` y `outline`.
    public static func entries(from events: [ToolEvent]) -> [WorkEntry] {
        var entries: [WorkEntry] = []
        for event in events { add(event, to: &entries) }
        return entries
    }

    static func add(_ event: ToolEvent, to entries: inout [WorkEntry]) {
        guard !event.text.isEmpty else { return }
        guard let info = event.toolInfo else {
            entries.append(.note(event))
            return
        }
        switch info.phase {
        case .start:
            entries.append(.call(start(event, info)))
        case .end where info.interrupted:
            // Sólo cierra una llamada abierta; si ya tiene resultado, no hay nada que cerrar.
            if let index = openIndex(info.name, in: entries), case var .call(call) = entries[index] {
                call.finished = true
                call.interrupted = true
                call.output = interruptedText
                entries[index] = .call(call)
            }
        case .end:
            if let index = openIndex(info.name, in: entries), case var .call(call) = entries[index] {
                finish(&call, event, info)
                entries[index] = .call(call)
            } else {
                var call = orphan(event, info)
                finish(&call, event, info)
                entries.append(.call(call))
            }
        }
    }

    private static func openIndex(_ name: String, in entries: [WorkEntry]) -> Int? {
        entries.lastIndex {
            if case let .call(call) = $0 { return !call.finished && call.name == name }
            return false
        }
    }

    /// Un resultado sin su inicio.
    private static func orphan(_ event: ToolEvent, _ info: ToolInfo) -> ToolCall {
        ToolCall(id: event.id, name: info.name, kind: ToolKind(tool: info.name),
                 description: fallbackDescription(info.name, nil))
    }

    public static func calls(from events: [ToolEvent]) -> [ToolCall] {
        entries(from: events).compactMap { if case let .call(call) = $0 { return call } else { return nil } }
    }

    /// La llamada que todavía no tiene resultado (la que está corriendo), si la hay.
    ///
    /// Empareja por el nombre, de atrás adelante y sin leer las salidas: se pregunta con cada paso
    /// nuevo, y un turno largo lleva megabytes de resultados.
    public static func running(in events: [ToolEvent]) -> ToolCall? {
        var ends: [String: Int] = [:]
        for event in events.reversed() where !event.text.isEmpty {
            guard let info = event.toolInfo else { continue }
            if info.phase == .end {
                ends[info.name, default: 0] += 1
            } else if let count = ends[info.name], count > 0 {
                ends[info.name] = count - 1
            } else {
                return start(event, info)
            }
        }
        return nil
    }

    /// Las llamadas sin resultado, para cerrarlas como interrumpidas cuando acaba el turno.
    public static func open(in events: [ToolEvent]) -> [ToolCall] {
        var open: [(event: ToolEvent, info: ToolInfo)] = []
        for event in events where !event.text.isEmpty {
            guard let info = event.toolInfo else { continue }
            if info.phase == .start {
                open.append((event, info))
            } else if let index = open.lastIndex(where: { $0.info.name == info.name }) {
                open.remove(at: index)
            }
        }
        return open.map { start($0.event, $0.info) }
    }

    /// Si el grupo tiene alguna llamada, o sólo avisos del sistema.
    public static func hasCalls(in events: [ToolEvent]) -> Bool {
        events.contains { event in
            guard !event.text.isEmpty, let info = event.toolInfo else { return false }
            return info.phase == .start || !info.interrupted
        }
    }

    /// Lo que hace falta para el grupo plegado: sus llamadas (nombre, clase y archivos) y sus
    /// avisos, sin leer las salidas. Una salida sólo se lee si es lo único que dice qué archivo era.
    public static func outline(of events: [ToolEvent]) -> (calls: [ToolCall], notes: [ToolEvent]) {
        var calls: [ToolCall] = []
        var notes: [ToolEvent] = []
        for event in events where !event.text.isEmpty {
            guard let info = event.toolInfo else {
                notes.append(event)
                continue
            }
            if info.phase == .start {
                calls.append(start(event, info))
                continue
            }
            let index = calls.lastIndex { !$0.finished && $0.name == info.name }
            if index == nil, info.interrupted { continue }
            var call = index.map { calls[$0] } ?? orphan(event, info)
            if info.interrupted {
                call.interrupted = true
            } else if call.target == nil, call.targets.isEmpty, call.kind.countsTargets {
                finish(&call, event, info)
            } else {
                call.failed = didFail(info, command: call.command, result: event.text)
            }
            call.finished = true
            if let index { calls[index] = call } else { calls.append(call) }
        }
        return (calls, notes)
    }

    /// Lo que dice una llamada que se quedó sin resultado.
    public static let interruptedText = "El turno terminó antes de que llegara el resultado."

    /// «Ejecutó 3 comandos, leyó 2 archivos, editó 1 archivo», en el orden en que aparecen. Lo que falló no se cuenta
    /// como hecho (lo dice `failures`), salvo los comandos: uno que falla también se ejecutó. Poner al día el plan sólo se
    /// dice si no hizo nada más: lo que cambió en él ya se ve en la miga de pan y encima del grupo.
    public static func summary(_ calls: [ToolCall]) -> String {
        let done = grouped(calls.filter { !$0.failed || $0.kind == .command })
        let groups = done.count > 1 ? done.filter { $0.kind != .plan } : done
        return sentence(groups.map { phrase($0.kind, $0.calls) }.joined(separator: ", "))
    }

    /// «1 comando y 2 ediciones fallaron»; nil si no falló nada. Con más de dos clases sólo se cuentan.
    public static func failures(_ calls: [ToolCall]) -> String? {
        let failed = calls.filter { $0.failed && !$0.interrupted }
        guard !failed.isEmpty else { return nil }
        let groups = grouped(failed)
        let what = groups.count > 2 ? "\(failed.count) acciones"
            : groups.map { $0.kind.counted($0.calls.count) }.joined(separator: " y ")
        return what + (failed.count == 1 ? " falló" : " fallaron")
    }

    // MARK: - Privado

    /// Salir con 1 es la respuesta de estos programas: `grep` no encontró nada, `diff` vio diferencias.
    private static let answering: Set<String> = ["grep", "egrep", "fgrep", "rg", "diff", "cmp", "lsof", "pgrep"]

    /// Si el resultado es un fallo para quien lo lee. El motor da por fallida cualquier orden que no salga con 0, y
    /// así salen también la que contesta que no y la que el propio agente detuvo.
    private static func didFail(_ info: ToolInfo, command: String?, result: String) -> Bool {
        guard info.saysItFailed, !info.failed else { return info.failed }
        let program = command?.split(separator: " ").first.map { (String($0) as NSString).lastPathComponent }
        if info.exitCode == 1, let program, answering.contains(program) { return false }
        return !(info.name == "command_status" && result.contains("\"detenido\": true"))
    }

    /// Las llamadas de cada clase, en el orden en que aparecen.
    private static func grouped(_ calls: [ToolCall]) -> [(kind: ToolKind, calls: [ToolCall])] {
        var groups: [(kind: ToolKind, calls: [ToolCall])] = []
        for call in calls {
            if let index = groups.firstIndex(where: { $0.kind == call.kind }) {
                groups[index].calls.append(call)
            } else {
                groups.append((call.kind, [call]))
            }
        }
        return groups
    }

    private static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private static func phrase(_ kind: ToolKind, _ calls: [ToolCall]) -> String {
        let count = calls.count
        // Cada archivo una vez; una llamada sin archivo conocido cuenta por sí sola.
        let distinct = Set(calls.flatMap { call -> [String] in
            if !call.targets.isEmpty { return call.targets }
            return [call.target ?? "#\(call.id)"]
        }).count
        func n(_ value: Int, _ one: String, _ many: String) -> String { "\(value) \(value == 1 ? one : many)" }
        switch kind {
        case .command: return "ejecutó " + n(count, "comando", "comandos")
        case .read: return "leyó " + n(distinct, "archivo", "archivos")
        case .list: return "exploró " + n(distinct, "carpeta", "carpetas")
        case .search: return "hizo " + n(count, "búsqueda", "búsquedas")
        case .edit: return "editó " + n(distinct, "archivo", "archivos")
        case .web: return count == 1 ? "consultó la web" : "consultó la web \(count) veces"
        case .image: return "miró " + n(distinct, "imagen", "imágenes")
        case .app: return count == 1 ? "usó una app" : "hizo \(count) acciones en apps"
        case .browser: return count == 1 ? "usó el navegador" : "hizo \(count) pasos en el navegador"
        case .agent:
            let started = calls.filter { $0.name == "spawn_agent" }.count
            return started > 0 ? "lanzó " + n(started, "subagente", "subagentes") : "coordinó subagentes"
        case .plan: return "actualizó el plan"
        case .tools: return "cargó herramientas"
        case .other: return "usó " + n(count, "herramienta", "herramientas")
        }
    }

    private static func start(_ event: ToolEvent, _ info: ToolInfo) -> ToolCall {
        let request = event.title
        let path = info.target ?? pythonField("path", in: request)
        let command = info.command
        let description = TextPreview.line(info.description ?? pythonField("description", in: request)
            ?? pythonField("purpose", in: request) ?? fallbackDescription(info.name, path))
        let kind = ToolKind(tool: info.name)
        let targets = info.targets.isEmpty && info.name == "apply_patch" ? patchFiles(in: request) : info.targets
        return ToolCall(id: event.id, name: info.name, kind: kind, description: description, command: command,
                        request: kind == .command && command != nil ? nil : request,
                        target: path ?? pythonField("url", in: request), targets: targets).started(event, info)
    }

    private static func finish(_ call: inout ToolCall, _ event: ToolEvent, _ info: ToolInfo) {
        call.finished = true
        call.endTime = event.time > 0 ? event.time : nil
        let body = event.text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let raw = body.count > 1 ? String(body[1]) : ""
        var object = (raw.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any]
        // Una salida demasiado larga llega envuelta: {"truncated": true, "text": "{…"}, con el JSON
        // del resultado cortado dentro. Se saca de ahí la salida de verdad, no el JSON con sus \n.
        if let wrapped = object, wrapped["truncated"] as? Bool == true, let inner = wrapped["text"] as? String {
            object = nil
            if call.exitCode == nil { call.exitCode = info.exitCode ?? partialInt("exit_code", in: inner) }
            if let error = partialString("error", in: inner) {
                call.failed = true
                call.output = clip(error)
            } else {
                call.output = clip((partialString("output", in: inner) ?? partialString("text", in: inner)
                                    ?? inner) + "\n…")
            }
        }
        if let object {
            if call.command == nil, let argv = object["argv"] as? [String] {
                call.command = argv.map(shellQuoted).joined(separator: " ")
            }
            if call.description == fallbackDescription(call.name, call.target),
               let purpose = (object["purpose"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !purpose.isEmpty {
                call.description = TextPreview.line(purpose)
            }
            if call.target == nil, let path = object["path"] as? String { call.target = path }
            call.exitCode = info.exitCode ?? object["exit_code"] as? Int
            if let id = object["proceso"] as? String {
                call.process = ProcessReport(id: id, isAlive: object["vivo"] as? Bool ?? (object["exit_code"] is NSNull),
                                             output: clip(object["salida_nueva"] as? String ?? ""))
            }
            if let error = object["error"] as? String {
                call.failed = true
                call.output = clip(error)
            } else if let output = object["output"] as? String {
                call.output = clip(output)
            } else if let text = object["text"] as? String {
                call.output = clip(text)
            } else {
                call.output = clip(pretty(object) ?? raw)
            }
        } else if call.output == nil {
            call.output = clip(raw)
        }
        if call.exitCode == nil { call.exitCode = info.exitCode }
        var result = info
        result.exitCode = call.exitCode
        if didFail(result, command: call.command, result: raw) { call.failed = true }
        call.diagnostics = info.diagnostics
        if call.kind == .command, call.request != nil, call.command != nil { call.request = nil }
        // Lo que se escribió en un campo de contraseña no se enseña, aunque un motor antiguo lo mandara.
        if call.name == "browser_type", object?["valor"] as? String == "(oculto)" || raw.contains("campo de contraseña") {
            call.request = call.request.map(hidingTypedText)
        }
    }

    /// Lo que se dice si el motor no mandó descripción (motores anteriores, sesiones guardadas).
    static func fallbackDescription(_ name: String, _ path: String?) -> String {
        let file = path.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 }
        switch name {
        case "run_command": return "Ejecutar una orden"
        case "run_checks": return "Pasar una comprobación"
        case "read_file": return "Leer " + (file ?? "un archivo")
        case "list_files": return file.map { "Ver los archivos de " + $0 } ?? "Ver los archivos del proyecto"
        case "search": return "Buscar en el proyecto"
        case "write_file": return "Escribir " + (file ?? "un archivo")
        case "edit_file": return "Editar " + (file ?? "un archivo")
        case "apply_patch": return "Aplicar un parche"
        case "inspect_image": return "Mirar " + (file ?? "una imagen")
        case "web_search": return "Buscar en la web"
        case "read_web": return "Leer una página web"
        case "update_plan": return "Actualizar el plan"
        case "command_status": return "Ver cómo va un proceso"
        case "find_processes": return "Ver si hay otros procesos"
        case "delegate_antigravity": return "Delegar a Antigravity"
        case "delegate_copilot": return "Consultar a GitHub Copilot"
        case "spawn_agent": return "Encargar a un subagente"
        case "wait_agent": return "Esperar a los subagentes"
        case "wrap_up": return "Cerrar el turno"
        case "browser_navigate": return "Abrir una página"
        case "browser_read": return "Leer la página"
        case "browser_click": return "Pulsar en la página"
        case "browser_type": return "Escribir en la página"
        case "browser_scroll": return "Desplazar la página"
        case "browser_screenshot": return "Captura del navegador"
        case "browser_eval": return "Ejecutar JavaScript en la página"
        case "browser_download": return "Descargar " + (file ?? "un archivo")
        default: return "Usar " + name
        }
    }

    /// `'clave': 'valor'` del repr de Python que llevan los inicios («Inicio read_file · {'path': 'x'}»).
    private static func pythonField(_ key: String, in text: String) -> String? {
        guard let range = text.range(of: "'\(key)': '") else { return nil }
        var value = ""
        var escaped = false
        for character in text[range.upperBound...] {
            if escaped { value.append(character); escaped = false; continue }
            if character == "\\" { escaped = true; continue }
            if character == "'" { return value.isEmpty ? nil : value }
            value.append(character)
        }
        return nil
    }

    /// Valor de texto de `"clave": "…` en un JSON cortado: se lee hasta la comilla de cierre o
    /// hasta donde llegue, deshaciendo los escapes.
    static func partialString(_ key: String, in text: String) -> String? {
        guard let range = text.range(of: "\"\(key)\": \"") else { return nil }
        var value = ""
        var iterator = text[range.upperBound...].makeIterator()
        while let character = iterator.next() {
            if character == "\"" { return value }
            guard character == "\\" else { value.append(character); continue }
            guard let escaped = iterator.next() else { break }
            switch escaped {
            case "n": value.append("\n")
            case "t": value.append("\t")
            case "r": value.append("\r")
            case "b", "f": break
            case "u":
                var hex = ""
                while hex.count < 4, let digit = iterator.next() { hex.append(digit) }
                if hex.count == 4, let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) {
                    value.unicodeScalars.append(scalar)
                }
            default: value.append(escaped)
            }
        }
        return value
    }

    private static func partialInt(_ key: String, in text: String) -> Int? {
        guard let range = text.range(of: "\"\(key)\": ") else { return nil }
        let digits = text[range.upperBound...].prefix { $0 == "-" || $0.isNumber }
        return Int(digits)
    }

    /// Archivos de un parche leídos del texto de inicio («*** Update File: a.py»), en motores
    /// que no mandaban `objetivos`.
    private static func patchFiles(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\*\*\* (?:Add|Update|Delete) File: (.+?)(?=\\n|\n|'|$)"#)
        else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var files: [String] = []
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text) {
                let file = String(text[r]).trimmingCharacters(in: .whitespaces)
                if !file.isEmpty, !files.contains(file) { files.append(file) }
            }
        }
        return files
    }

    private static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet(charactersIn: "@%+=:,./-_").union(.alphanumerics)
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static func pretty(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func clip(_ text: String) -> String {
        text.count > outputLimit ? String(text.prefix(outputLimit)) + "\n…" : text
    }
}

extension ToolEvent {
    /// Los datos de la llamada: los del motor o, si no vienen, los que se leen del texto
    /// («Inicio read_file · …» abre; «read_file\n{…}» cierra). nil en los avisos del sistema.
    public var toolInfo: ToolInfo? {
        if let tool { return tool }
        guard role == "tool" else { return nil }
        if text.hasPrefix("Inicio ") {
            let head = title
            let name = head.components(separatedBy: " · ").first ?? head
            return name.isEmpty ? nil : ToolInfo(name: name, phase: .start)
        }
        let name = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return name.isEmpty || name.contains(" ") ? nil : ToolInfo(name: name, phase: .end)
    }
}

/// Lo que se escribió en un campo de contraseña del navegador propio.
extension ToolCalls {

    /// `'text': '…'` del inicio de browser_type, cambiado por «••••».
    static func hidingTypedText(_ request: String) -> String {
        guard let range = request.range(of: "'text': ") else { return request }
        let rest = request[range.upperBound...]
        guard let quote = rest.first, quote == "'" || quote == "\"" else { return request }
        var end = rest.index(after: rest.startIndex)
        var escaped = false
        while end < rest.endIndex {
            let character = rest[end]
            if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == quote { break }
            end = rest.index(after: end)
        }
        let close = end < rest.endIndex ? rest.index(after: end) : end
        return String(request[..<range.upperBound]) + "'••••'" + String(request[close...])
    }
}
