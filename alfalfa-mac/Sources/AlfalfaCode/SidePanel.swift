import AlfalfaKit
import SwiftUI

/// Panel derecho: Cambios, Contexto y Entorno, cada uno plegable como en Claude Code.
/// Lo plegado se recuerda entre sesiones.
struct SidePanel: View {
    /// Archivos cambiados que se pintan en «Cambios»; el resto se cuenta.
    static let shownFiles = 60
    let folder: String?
    let snapshot: GitSnapshot?
    let ollama: Bool?
    let timeline: Timeline?
    /// El proveedor del modelo («ollama», «openai»…), o nil si aún no hay modelo, y su nombre para mostrar.
    var providerID: String? = "ollama"
    var providerName = "Ollama"
    var canCompact = false
    var onCompact: (() -> Void)?
    var onStopProcess: ((String) -> Void)?
    /// Ahorro o Contexto completo, con un modelo que cobra más por contexto largo.
    var onCompactionPoint: ((CompactionPoint) -> Void)?
    /// El tope propio de la sesión (nil: sigue el de Ajustes) y cómo cambiarlo desde el panel.
    var sessionCap: SessionCap?
    var onSessionCap: ((SessionCap?) -> Void)?
    var onRemovePermission: ((String) -> Void)?
    /// «Vista enriquecida» de la sesión: nil si el motor no admite el interruptor (o aún no lo dijo).
    var richView: Bool?
    var onRichView: ((Bool) -> Void)?
    var appControlPreviewStore: AppControlPreviewStore?

    @AppStorage("panel.contexto.abierto") private var contextOpen = true
    @AppStorage("panel.entorno.abierto") private var environmentOpen = true
    @AppStorage("panel.cambios.abierto") private var changesOpen = true
    @AppStorage("panel.avisosMCP.abierto") private var mcpNoticesOpen = false
    @AppStorage("panel.contexto.mcp.abierto") private var mcpListOpen = false
    @AppStorage("panel.contexto.memoria.abierto") private var memoryListOpen = false
    @AppStorage("panel.procesos.abierto") private var processesOpen = true
    @AppStorage("panel.subagentes.abierto") private var subagentsOpen = true

    var body: some View {
        FillingSpace { details }
            .background(Theme.background)
            .accessibilityLabel("Detalles")
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let timeline {
                    // Lo primero, el código que cambió, que es lo que se viene a mirar. El contexto y el sitio, detrás.
                    changesSection
                    separator
                    running(timeline)
                    PanelSection(title: "Contexto", open: $contextOpen, trailing: { contextUsed(timeline) },
                                 content: { context(timeline) })
                    separator
                    mcpNotices(timeline)
                    PanelSection(title: "Entorno", open: $environmentOpen) { environment }
                } else {
                    PanelSection(title: "Entorno", open: $environmentOpen) { environment }
                    separator
                    changesSection
                }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Lo que está en marcha en la sesión: sus subagentes, lo que dejó abierto y la app que controla.
    @ViewBuilder private func running(_ timeline: Timeline) -> some View {
        if !timeline.subagents.isEmpty {
            PanelSection(title: "Subagentes", open: $subagentsOpen, trailing: { subagentCount(timeline) }) {
                subagents(timeline)
            }
            separator
        }
        if !timeline.processes.isEmpty {
            PanelSection(title: "Procesos", open: $processesOpen, trailing: { processCount(timeline) }) {
                processes(timeline)
            }
            separator
        }
        if let store = appControlPreviewStore {
            AppControlPreviewView(store: store, running: timeline.status.isRunning).id(store)
        }
    }

    @ViewBuilder private func mcpNotices(_ timeline: Timeline) -> some View {
        let notices = timeline.mcpNotices
        if !notices.isEmpty {
            PanelSection(title: "Avisos de MCP", open: $mcpNoticesOpen) {
                ForEach(notices) { notice in
                    Text(notice.text.dropFirst("MCP · ".count))
                        .font(.caption).foregroundStyle(Theme.secondary)
                        .textSelection(.enabled)
                }
            }
            separator
        }
    }

    private var separator: some View {
        Divider().overlay(Theme.border).padding(.vertical, 14)
    }

    // MARK: - Contexto

    /// Con la sección plegada, lo que importa de ella.
    @ViewBuilder private func contextUsed(_ timeline: Timeline) -> some View {
        if !contextOpen, timeline.contextLimit > 0 {
            Text("\(Int((timeline.contextFraction * 100).rounded())) %")
                .font(.callout).foregroundStyle(Theme.secondary).monospacedDigit()
        }
    }

    /// Como el panel de Claude Code: % usado, la barra por partes, cada parte con sus tokens,
    /// lo que no ocupa contexto (herramientas diferidas), las listas plegables y, al pie,
    /// cuánto falta para la compactación automática con el botón «Compactar sesión».
    private func context(_ timeline: Timeline) -> some View {
        let tools = timeline.items.reduce(0) { count, item in
            if case let .events(_, events) = item { return count + events.filter { $0.text.hasPrefix("Inicio ") }.count }
            return count
        }
        let messages = timeline.items.filter { if case .user = $0 { return true } else if case .agent = $0 { return true } else { return false } }.count
        let parts = ContextParts(timeline: timeline)
        let limit = timeline.contextLimit
        return VStack(alignment: .leading, spacing: 12) {
            if limit > 0 {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int((timeline.contextFraction * 100).rounded()))% usado").font(.body.weight(.semibold))
                    Spacer()
                    Text("\(compact(timeline.contextUsed)) / \(compact(limit))")
                        .font(.callout).foregroundStyle(Theme.muted)
                }
                ContextBar(parts: parts.bar, limit: limit).frame(height: 6)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(parts.rows) { row in
                        partRow(color: row.color, name: row.name, tokens: row.tokens, limit: limit, help: row.help)
                    }
                    partRow(color: Theme.border, name: "Espacio libre", tokens: parts.free, limit: limit,
                            help: "Lo que aún cabe antes de la reserva de compactación.")
                }
                if !parts.deferred.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(parts.deferred) { row in
                            partRow(color: Theme.border.opacity(0.6), name: row.name, tokens: row.tokens, limit: 0,
                                    help: row.help)
                        }
                    }
                }
                lists(timeline)
                if parts.estimated {
                    Text("Reparto estimado por tamaño; el total lo mide \(providerName).")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
            } else {
                Text("Aún sin medir: se mide en la primera respuesta del modelo.")
                    .font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            compactFooter(timeline)
            if limit > 0, timeline.compactThreshold != nil {
                CompactionPointRow(point: timeline.compactionPoint, limit: limit, tier: timeline.priceTier,
                                   onChange: onCompactionPoint)
            }
            VStack(alignment: .leading, spacing: 4) {
                stat("Mensajes", "\(messages)")
                stat("Acciones", "\(tools)")
                stat("Tokens gastados en la sesión", compact(timeline.totalTokens))
                    .help(timeline.tokenUsage?.text ?? "")
                if let text = timeline.tokenUsage?.equivalentText {
                    stat("Equivalente en API", text)
                        .help("Orientativo: lo que costaría por API. Tu plan no cobra por token y no cuenta como gasto.")
                }
                if let cost = timeline.totalCost {
                    // Con los precios de models.dev: orientativo, no la factura del proveedor.
                    stat("Coste estimado de la sesión", CatalogFormat.cost(cost))
                }
                if let tokens = timeline.lastTurnTokens {
                    stat("Último turno", compact(tokens) + " tokens"
                         + (timeline.lastTurnCost.map { " · " + CatalogFormat.cost($0) } ?? ""))
                }
                if let cache = timeline.cacheSavings {
                    // Lo que habrían costado sin caché frente a lo que costaron (Anthropic y OpenAI).
                    stat("Caché", cache.savedText ?? compact(cache.read) + " tokens leídos")
                        .help(cache.detail)
                }
                if let onSessionCap {
                    // Editable ahí mismo, también sin tope todavía (para poner uno).
                    SessionBudgetRow(budget: timeline.budget, spent: timeline.totalCost, sessionCap: sessionCap,
                                     onChange: onSessionCap)
                } else if let budget = timeline.budget, budget.session.cap != nil {
                    stat("Presupuesto de la sesión", budget.session.text)
                }
                if let budget = timeline.budget, budget.month.cap != nil { stat("Presupuesto del mes", budget.month.text) }
                if let onRemovePermission, !timeline.jobPermissions.isEmpty {
                    JobPermissionsList(permissions: timeline.jobPermissions, onRemove: onRemovePermission)
                }
            }
            .padding(.top, 2)
        }
    }

    /// «Herramientas MCP 3» y «Archivos de memoria 1», plegables como en Claude Code.
    @ViewBuilder private func lists(_ timeline: Timeline) -> some View {
        let mcpTools = timeline.mcpContext?.tools ?? []
        let memory = timeline.contextDetails?.memoryFiles ?? []
        if !mcpTools.isEmpty || !memory.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !mcpTools.isEmpty {
                    ContextList(title: "Herramientas MCP", entries: mcpTools, open: $mcpListOpen) { $0 }
                }
                if !memory.isEmpty {
                    ContextList(title: "Archivos de memoria", entries: memory, open: $memoryListOpen) {
                        Presentation.abbreviate($0)
                    }
                }
            }
        }
    }

    @ViewBuilder private func compactFooter(_ timeline: Timeline) -> some View {
        if let onCompact {
            HStack(spacing: 10) {
                Group {
                    if timeline.compacting {
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Compactando…") }
                    } else if let left = timeline.tokensUntilCompaction {
                        Text(left == 0 ? "Se compactará en la siguiente respuesta" : compact(left) + " hasta la compactación")
                    } else {
                        Text("Resume la conversación para liberar contexto")
                    }
                }
                .font(.callout).foregroundStyle(Theme.muted).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: onCompact) {
                    // El botón nunca se corta («Compactar se…»): es el texto de al lado el que baja de línea.
                    Text("Compactar sesión").font(.callout.weight(.medium))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Theme.control, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(canCompact ? Theme.text : Theme.muted)
                }
                .buttonStyle(.plain).disabled(!canCompact)
                .layoutPriority(1)
                .help("Resume la conversación para el modelo y sigue desde ese resumen; el historial completo se conserva. "
                      + "Con /compactar y un texto detrás eliges qué conservar.")
            }
        }
    }

    private func partRow(color: Color, name: String, tokens: Int, limit: Int, help: String? = nil) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 11, height: 11)
            Text(name).foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer()
            Text(compact(tokens)).foregroundStyle(Theme.secondary).monospacedDigit()
            Text(limit > 0 ? percent(tokens, of: limit) : "—").foregroundStyle(Theme.muted).monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
        .font(.callout)
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }

    private func percent(_ value: Int, of total: Int) -> String {
        guard total > 0 else { return "—" }
        return String(format: "%.1f%%", Double(value) * 100 / Double(total))
    }

    private func stat(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).monospacedDigit() }.font(.callout).foregroundStyle(Theme.secondary)
    }

    private func compact(_ value: Int) -> String { ContextFormat.tokens(value) }

    // MARK: - Subagentes

    @ViewBuilder private func subagentCount(_ timeline: Timeline) -> some View {
        let working = timeline.workingSubagents.count
        if working > 0 {
            Text("\(working) trabajando").font(.callout.weight(.semibold)).foregroundStyle(Theme.alfalfa)
        }
    }

    /// Cada subagente con su tipo, modelo y estado; mientras trabaja, su paso actual, y al
    /// terminar, el principio de su informe. Sus pasos se despliegan debajo.
    private func subagents(_ timeline: Timeline) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(timeline.subagents.reversed()) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "circle.fill").font(.system(size: 7))
                            .foregroundStyle(item.working ? Theme.alfalfa
                                             : item.state == "terminado" ? Theme.muted : Theme.danger)
                        Text(item.name).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.tail).help(item.name)
                    }
                    .font(.callout.weight(.medium))
                    // El reloj, sólo mientras trabaja: uno ya terminado no vuelve a pintar el panel cada segundo.
                    SecondTicker(since: item.since > 0 ? item.since : nil, active: item.working) { now in
                        Text(Self.subagentText(item, now: now.timeIntervalSince1970))
                    }
                    .font(.callout).foregroundStyle(Theme.muted)
                    let detail = item.working ? item.activity : (item.report.isEmpty ? item.error : item.report)
                    if !detail.isEmpty {
                        Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
                            .lineLimit(item.working ? 2 : 4).textSelection(.enabled)
                    }
                    let steps = timeline.subagentSteps[item.id] ?? []
                    if !steps.isEmpty {
                        DisclosureGroup("Pasos (\(steps.count))") {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(steps.suffix(40).enumerated()), id: \.offset) { _, step in
                                    Text(Self.stepText(step)).font(.system(.subheadline, design: .monospaced))
                                        .foregroundStyle(Theme.secondary).lineLimit(3).textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }

    static func subagentText(_ item: Subagent, now: Double) -> String {
        var parts = [item.id, item.type]
        if !item.model.isEmpty { parts.append(item.model.replacingOccurrences(of: ":cloud", with: "")) }
        var state = item.state
        if item.since > 0 { state += " · " + ToolEvent.durationText((item.until ?? now) - item.since) }
        parts.append(state)
        if item.steps > 0 { parts.append("\(item.steps) \(item.steps == 1 ? "acción" : "acciones")") }
        return parts.joined(separator: " · ")
    }

    static func stepText(_ step: AgentEvent) -> String {
        // Acotado: el primer paso es el encargo entero (hasta 20 000 caracteres en una línea).
        TextPreview.subagentStep(step)
    }

    // MARK: - Procesos

    @ViewBuilder private func processCount(_ timeline: Timeline) -> some View {
        let live = timeline.liveProcesses.count
        if live > 0 {
            Text("\(live) abierto\(live == 1 ? "" : "s")").font(.callout.weight(.semibold))
                .foregroundStyle(Theme.alfalfa)
        }
    }

    /// Como /ps de Codex: cada orden en segundo plano, cuánto lleva, sus últimas líneas y Detener.
    private func processes(_ timeline: Timeline) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(timeline.processes.reversed()) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "circle.fill").font(.system(size: 7))
                            .foregroundStyle(item.alive ? Theme.alfalfa : Theme.muted)
                        Text(item.command).font(.system(.callout, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                            .help(item.command)
                        Spacer(minLength: 4)
                        if item.alive, let onStopProcess {
                            Button("Detener") { onStopProcess(item.id) }
                                .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(Theme.danger)
                        }
                    }
                    processState(item).font(.callout).foregroundStyle(Theme.muted)
                    if !item.lastLines.isEmpty {
                        Text(item.lastLines.joined(separator: "\n")).font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(Theme.secondary).lineLimit(3).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func processState(_ item: BackgroundProcess) -> some View {
        SecondTicker(since: item.since > 0 ? item.since : nil, active: item.alive) { now in
            Text(Self.processText(item, now: now.timeIntervalSince1970))
        }
    }

    static func processText(_ item: BackgroundProcess, now: Double) -> String {
        var state: String
        if item.alive {
            state = "abierto"
            if item.since > 0 { state += " · " + ToolEvent.durationText(now - item.since) }
        } else if item.stopped {
            state = "detenido"
        } else {
            state = "terminó con código " + (item.exitCode.map(String.init) ?? "?")
        }
        return item.id + " · " + state + (item.unsandboxed ? " · sin sandbox" : "")
    }

    // MARK: - Entorno

    private var environment: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(folder.map(Presentation.abbreviate) ?? "Sin carpeta", systemImage: "folder")
                .lineLimit(2).truncationMode(.middle)
            Label {
                Text(branchText)
            } icon: {
                Image(systemName: "arrow.triangle.branch")
            }
            if let richView, let onRichView {
                // Como «Remote Control» en el panel de Claude: el agente dibuja pantallas en el chat o sólo escribe.
                Toggle(isOn: Binding(get: { richView }, set: onRichView)) {
                    Label("Vista enriquecida", systemImage: "rectangle.on.rectangle")
                }
                .toggleStyle(.switch).controlSize(.mini)
                .help(richView ? "El agente puede dibujar pantallas en el chat: tarjetas, tablas, formularios."
                      : "El agente contesta sólo con texto. Las pantallas que ya dibujó se siguen viendo.")
                .accessibilityLabel("Vista enriquecida: pantallas del agente en el chat")
            }
            if providerID == "ollama" {
                Label {
                    HStack(spacing: 8) {
                        Text("Ollama")
                        Text(ollama == true ? "conectado" : (ollama == false ? "sin conexión" : "comprobando"))
                            .foregroundStyle(Theme.secondary)
                    }
                } icon: {
                    Image(systemName: "circle.fill").font(.system(size: 9))
                        .foregroundStyle(ollama == true ? Theme.done : (ollama == false ? Theme.danger : Theme.muted))
                }
            } else if providerID != nil {
                // Con OpenAI, Anthropic u otro proveedor en la nube, el estado de Ollama no importa.
                Label {
                    HStack(spacing: 6) {
                        Text(providerName)
                        Text("proveedor del modelo").foregroundStyle(Theme.secondary)
                    }
                } icon: {
                    Image(systemName: "cloud")
                }
            }
        }
        .labelStyle(PanelRowStyle()).font(.callout).foregroundStyle(Theme.text)
    }

    private var branchText: String {
        if snapshot?.gitAvailable == false { return "git no está en este Mac" }
        guard let snapshot, let branch = snapshot.branch else { return "sin repositorio git" }
        let count = snapshot.files.count
        return "\(branch) · " + (count == 0 ? "sin cambios" : count == 1 ? "1 archivo cambiado"
            : "\(count) archivos cambiados")
    }

    // MARK: - Cambios

    private var changesSection: some View {
        PanelSection(title: "Cambios", open: $changesOpen, trailing: { changeTotals }, content: { changes })
    }

    @ViewBuilder private var changeTotals: some View {
        if let snapshot, !snapshot.files.isEmpty {
            HStack(spacing: 6) {
                Text("+\(snapshot.added)").foregroundStyle(Theme.alfalfa)
                Text("−\(snapshot.removed)").foregroundStyle(Theme.danger)
            }
            .font(.body.weight(.semibold)).monospacedDigit()
        }
    }

    @ViewBuilder private var changes: some View {
        if let snapshot, !snapshot.files.isEmpty {
            let startsOpen = DiffFile.startOpen(snapshot.files)
            VStack(alignment: .leading, spacing: 6) {
                // Miles de archivos cambiados (un borrado masivo) colgaban el panel: se enseñan los
                // primeros y cuántos faltan; los totales siguen siendo los de todos.
                ForEach(snapshot.files.prefix(Self.shownFiles)) { file in
                    FileDiff(file: file, startsOpen: startsOpen)
                }
                if snapshot.files.count > Self.shownFiles {
                    Text("y \(snapshot.files.count - Self.shownFiles) archivos más")
                        .font(.callout).foregroundStyle(Theme.muted)
                }
                Divider().overlay(Theme.border).padding(.top, 8)
                Text("Sin commit: tú decides en git.").font(.callout).foregroundStyle(Theme.secondary)
                    .padding(.top, 2)
            }
        } else {
            Text(nothingChanged).font(.callout).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nothingChanged: String {
        guard let snapshot else { return "Sin datos" }
        if !snapshot.gitAvailable { return "Para ver los cambios hace falta git, que no está en este Mac." }
        return snapshot.branch == nil ? "La carpeta no tiene repositorio git: no hay con qué comparar."
            : "Nada ha cambiado desde el último commit."
    }
}

/// Sección del panel con título y flecha; un clic la pliega o la abre.
struct PanelSection<Content: View, Trailing: View>: View {
    let title: String
    @Binding var open: Bool
    var trailing: () -> Trailing
    var content: () -> Content

    init(title: String, open: Binding<Bool>, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self._open = open
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(title).font(.headline).foregroundStyle(Theme.text)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.secondary).rotationEffect(.degrees(open ? 0 : -90))
                    Spacer()
                    trailing()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title).accessibilityValue(open ? "abierta" : "plegada")
            if open { content() }
        }
    }
}

/// Cada parte del contexto, con su color en la barra y en la lista, como en Claude Code:
/// primero lo que se mide, luego lo añadido desde la última medida y la reserva que la
/// compactación automática nunca deja llenar.
struct ContextParts {
    struct Row: Identifiable {
        let name: String
        let tokens: Int
        let color: Color
        var help: String?
        var id: String { name }
    }

    let rows: [Row]
    /// Lo que no ocupa contexto: el catálogo MCP diferido.
    let deferred: [Row]
    let free: Int
    let estimated: Bool

    /// Segmentos de la barra: todas las filas con tokens.
    var bar: [Row] { rows }

    init(timeline: Timeline) {
        var rows: [Row]
        if let parts = timeline.contextBreakdown {
            rows = [
                Row(name: "Mensajes", tokens: parts.messages, color: Color(hex: 0x5B8DEF)),
                Row(name: "Herramientas MCP", tokens: parts.mcp, color: Color(hex: 0xE07A3F),
                    help: "Esquemas MCP cargados y buscar_herramientas."),
                Row(name: "Herramientas", tokens: parts.tools, color: Color(hex: 0x3FB39A),
                    help: "Las herramientas propias de AlfalfaCode."),
                Row(name: "Instrucciones", tokens: parts.system, color: Color(hex: 0xD9A53B),
                    help: "Las instrucciones del arnés y del modo."),
                Row(name: "Complementos", tokens: parts.plugins, color: Color(hex: 0xB07CE0),
                    help: "Habilidades y órdenes de los complementos autorizados."),
                Row(name: "Instrucciones MCP", tokens: parts.mcpInstructions, color: Color(hex: 0xC98A6B),
                    help: "El resumen de una línea de cada servidor MCP."),
                Row(name: "Archivos de memoria", tokens: parts.memory, color: Color(hex: 0x8FA3B8),
                    help: "AGENTS.md del usuario y del proyecto.")
            ].filter { $0.tokens > 0 }
            estimated = true
        } else {
            rows = [Row(name: "Usado", tokens: timeline.contextTokens, color: Theme.alfalfa)]
            estimated = false
        }
        if timeline.contextSinceMeasure > 0 {
            rows.append(Row(name: "Desde la última medida", tokens: timeline.contextSinceMeasure, color: Color(hex: 0x7A8694),
                            help: "Lo añadido después de la última respuesta medida: la respuesta final y lo que devolvieron las herramientas."))
        }
        let reserve = timeline.compactReserve
        if reserve > 0 {
            rows.append(Row(name: "Reserva de compactación", tokens: reserve, color: Color(hex: 0x4A525C),
                            help: "La compactación automática salta antes de llegar aquí para que quepa el resumen."))
        }
        self.rows = rows
        free = max(0, timeline.contextLimit - timeline.contextUsed - reserve)
        if let mcp = timeline.mcpContext, mcp.deferredCount > 0 {
            deferred = [Row(name: "Herramientas MCP (diferidas)", tokens: mcp.deferredTokens, color: Theme.border,
                            help: "\(mcp.deferredCount) herramientas que no ocupan contexto hasta que el modelo las carga con buscar_herramientas.")]
        } else {
            deferred = []
        }
    }
}

/// Lista plegable del panel con su número a la derecha («Herramientas MCP  3 ›»).
struct ContextList: View {
    let title: String
    let entries: [ContextEntry]
    @Binding var open: Bool
    let label: (String) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).foregroundStyle(Theme.secondary)
                    Spacer()
                    Text("\(entries.count)").foregroundStyle(Theme.muted).monospacedDigit()
                }
                .font(.callout).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title).accessibilityValue("\(entries.count), " + (open ? "abierta" : "plegada"))
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entries) { entry in
                        HStack(spacing: 8) {
                            Text(label(entry.name)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(ContextFormat.tokens(entry.tokens)).monospacedDigit()
                        }
                        .font(.callout).foregroundStyle(Theme.muted)
                        .help(entry.name)
                    }
                }
                .padding(.leading, 17)
            }
        }
    }
}

/// Barra del contexto por partes, sobre el total que admite el modelo.
struct ContextBar: View {
    let parts: [ContextParts.Row]
    let limit: Int

    var body: some View {
        GeometryReader { proxy in
            // Cada parte se ve aunque sea mínima: 2 puntos y su separación, que salen del ancho y no se le suman.
            let room = max(0, proxy.size.width - 3.5 * CGFloat(parts.count))
            HStack(spacing: 1.5) {
                ForEach(parts) { part in
                    Rectangle().fill(part.color).frame(width: 2 + room * CGFloat(part.tokens) / CGFloat(max(limit, 1)))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.border)
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}

/// Diferencias de un archivo; se pliega pulsando su nombre.
/// Un archivo cambiado del panel. El diff se pinta como **un solo** texto con color por línea, y no
/// como un texto seleccionable por línea: con miles de líneas (6.692 archivos en CuyWorld) el
/// sistema de foco de SwiftUI recorría todas esas vistas con cada tecla y la app se colgaba.
struct FileDiff: View {
    /// Líneas que se pintan; el resto se cuenta.
    static let shownLines = 80
    /// Caracteres de cada línea: antes se cortaba a una línea de pantalla.
    static let lineLength = 240

    let file: DiffFile
    @State private var open: Bool

    init(file: DiffFile, startsOpen: Bool = true) {
        self.file = file
        _open = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.secondary).rotationEffect(.degrees(open ? 0 : -90))
                    // Si no cabe, se corta por delante: el nombre del archivo es lo del final.
                    Text(file.path).font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.text).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 6)
                    counts
                }
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(file.path)
            .accessibilityLabel(file.path + (file.isNew ? ", nuevo" : ""))
            .accessibilityValue("\(file.added) añadidas, \(file.removed) quitadas, \(open ? "abierto" : "plegado")")
            if open {
                DiffBlocks(lines: Array(file.lines.prefix(Self.shownLines)))
                if file.lines.count > Self.shownLines {
                    Text("… y \(file.lines.count - Self.shownLines) líneas más")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    // MARK: - Propiedades privadas

    /// «nuevo», +5 −2: qué le pasó al archivo sin tener que abrirlo.
    private var counts: some View {
        HStack(spacing: 6) {
            if file.isNew { Text("nuevo").foregroundStyle(Theme.secondary) }
            if file.added > 0 { Text("+\(file.added)").foregroundStyle(Theme.alfalfa) }
            if file.removed > 0 { Text("−\(file.removed)").foregroundStyle(Theme.danger) }
        }
        .font(.callout).monospacedDigit().fixedSize()
    }
}
