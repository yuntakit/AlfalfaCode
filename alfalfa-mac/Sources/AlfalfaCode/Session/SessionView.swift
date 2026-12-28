import AlfalfaKit
import SwiftUI

/// Pantalla de sesión: conversación, composición y, a la derecha, el navegador, la terminal o el panel de detalles.
struct SessionView: View {

    // MARK: - Constantes

    private static let bottomID = "final-de-la-conversacion"
    private static var hasScrollGeometry: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    // MARK: - Propiedades

    @ObservedObject var session: LiveSession
    @EnvironmentObject private var app: AppModel
    var notice: String?
    @State private var planningQueue = false
    @State private var prototyping = false
    @State private var showingBrowserActivity = false

    var body: some View {
        let terminals = TerminalHub.shared.terminals(for: session)
        ConversationWithPane {
            VStack(spacing: 0) {
                header(terminals)
                let path = session.timeline.path
                if path.isWorthShowing {
                    PathBar(path: PathCrumbs(path, isWorking: isWorking), board: session.board, choose: choose).equatable()
                }
                PathSpace(session: session, board: session.board, isWorking: isWorking) { FillingSpace { conversation } }
                    .environment(\.runInTerminal, RunInTerminal(terminals: terminals))
                    .environment(\.openURL, session.openLink)
                    .environment(\.agentFiles, session.agentFiles)
                if let queue = session.timeline.taskQueue { TaskQueueCard(queue: queue, session: session) }
                Composer(session: session)
            }
            // La alfalfa de la cabecera y de la fila viva crece con el contexto de esta sesión.
            .environment(\.alfalfaGrowth, session.timeline.plantGrowth)
            .frame(maxWidth: .infinity)
            SessionBrowserSlot(browser: session.browser, terminals: terminals) {
                SessionSidePane(terminals: terminals) {
                    let provider = app.modelIndex.provider(of: session.model)
                    PathSidePanel(session: session, board: session.board, isWorking: isWorking) {
                        SidePanel(folder: session.cwd.path, snapshot: session.snapshot, ollama: session.ollama,
                                  timeline: session.timeline, providerID: provider, providerName: app.providerName(provider),
                                  canCompact: session.canCompact,
                                  onCompact: { session.compact() }, onStopProcess: { session.stopProcess($0) },
                                  onCompactionPoint: { session.setCompactionPoint($0) },
                                  sessionCap: session.sessionCap,
                                  onSessionCap: session.sessionID == nil ? nil : { session.setSessionCap($0) },
                                  onRemovePermission: { session.removeJobPermission($0) },
                                  richView: session.richViewAvailable && session.sessionID != nil ? session.richView : nil,
                                  onRichView: { session.setRichView($0) },
                                  appControlPreviewStore: appControlPreviewStore)
                    }
                }
            }
        }
        .sheet(isPresented: $prototyping) {
            if !prototypeParticipants.isEmpty {
                BrainstormPrototypeSheet(
                    participants: prototypeParticipants,
                    directory: session.cwd,
                    start: { app.startBrainstormPrototype(from: session, participant: $0, reference: $1) }
                )
            }
        }
    }

    // MARK: - Propiedades privadas

    /// Hay un turno en marcha, aquí o en otro proceso.
    private var isWorking: Bool { session.timeline.status.isRunning || session.runningElsewhere }

    private var prototypeParticipants: [(name: String, selection: BrainstormParticipant)] {
        (session.brainstorm?.participants ?? []).enumerated().compactMap { index, participant in
            guard !participant.isClaudeCode else { return nil }
            return (BrainstormConfiguration.participantName(index), participant)
        }
    }

    private var activityStore: BrowserActivityStore? {
        guard let id = session.sessionID else { return nil }
        return BrowserActivityStore(home: Attachments.directory().deletingLastPathComponent(), sessionID: id)
    }

    private var appControlPreviewStore: AppControlPreviewStore? {
        guard let id = session.sessionID else { return nil }
        return AppControlPreviewStore(home: SessionsWatcher.directory().deletingLastPathComponent(), sessionID: id)
    }

    /// La alfalfa de la cabecera, quieta: crece con el contexto y rebrota al compactar.
    private var plant: some View {
        let stage = AlfalfaPlant.stage(for: session.timeline.plantGrowth).label
        let context = session.timeline.contextLimit > 0
            ? "\(Int((session.timeline.contextFraction * 100).rounded())) % del contexto usado"
            : "contexto aún sin medir"
        return AlfalfaActivityIcon(phase: .done, size: 22)
            .help("Alfalfa en \(stage) · \(context)")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Alfalfa en \(stage), \(context)")
    }

    /// En una cabecera estrecha, los avisos se quedan en su icono y el que no lo tiene se quita: el título importa más.
    @ViewBuilder private func dormantHint(narrow: Bool) -> some View {
        if session.runningElsewhere, let wait = session.externalWait {
            Label(wait.text, systemImage: "hand.raised").labelStyle(HeaderHintStyle(iconOnly: narrow))
                .font(.system(size: 12)).foregroundStyle(Theme.warning)
                .help("Trabaja en otro proceso y espera una respuesta. Contéstala donde la lanzaste "
                      + "(la terminal, Claude Code…): \(wait.text)")
        } else if session.runningElsewhere {
            Label("En marcha en otro proceso", systemImage: "arrow.triangle.2.circlepath")
                .labelStyle(HeaderHintStyle(iconOnly: narrow))
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .help("Un encargo lanzado fuera de la app (la terminal, Claude Code…) trabaja en esta sesión. "
                      + "Se actualiza sola; podrás continuarla aquí cuando termine.")
        } else if session.resumableWithoutMessage {
            Button { session.wake(with: nil) } label: {
                Label("Reanudar", systemImage: "arrow.clockwise").font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 10).frame(minHeight: 26)
                    .background(Theme.light, in: RoundedRectangle(cornerRadius: 7))
                    .foregroundStyle(Theme.dark).fixedSize()
            }
            .buttonStyle(.plain).help("Continuar el encargo donde se quedó")
        } else if !narrow {
            Text("Escribe para continuar la sesión").font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize()
        }
    }

    @State private var atBottom = true
    @State private var follow = ConversationFollow()
    /// El paso al que se acaba de llegar, con su título iluminado.
    @State private var arrived: Int?

    private var conversation: some View {
        let firstPending = session.timeline.pendingPermissions.first?.id
        return ScrollViewReader { proxy in
            ScrollView {
                let all = session.timeline.visibleConversation
                let hidden = session.window.hidden(in: all)
                let items = Array(all.dropFirst(hidden))
                let synthesisID = session.brainstormDiscussion?.itemID
                // Sólo el último grupo de acciones es el que está trabajando ahora, y sólo si es de
                // este turno: el de antes del último mensaje ya no corre. Si el agente escribió
                // después, el grupo terminó y lo que sigue es pensar (la fila de abajo).
                let lastUser = items.lastIndex { if case .user = $0 { return true } else { return false } }
                let lastAgent = items.lastIndex { if case .agent = $0 { return true } else { return false } }
                let lastEvents = items.lastIndex { if case .events = $0 { return true } else { return false } }
                let status = session.timeline.status
                let liveWork = status.isRunning && (lastEvents ?? -1) > max(lastUser ?? -1, lastAgent ?? -1)
                    ? lastEvents : nil
                // VStack y no LazyVStack: la lista perezosa, con filas de alto variable, el seguimiento
                // del final y algo animado, entraba en un bucle de layout que colgaba la app al 100 %.
                VStack(alignment: .leading, spacing: 22) {
                    if hidden > 0 { earlierButton(hidden, before: items.first?.id, proxy) }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let facts = facts(items, index, firstPending: firstPending, liveWork: index == liveWork,
                                          writing: status.isRunning && index == lastAgent)
                        MeasuredRow { ItemView(item: item, session: session, app: app, facts: facts).equatable() }
                            .id(item.id)
                        if item.id == synthesisID, !prototypeParticipants.isEmpty {
                            Button { prototyping = true } label: {
                                Label("Prototipar…", systemImage: "photo")
                            }
                        }
                    }
                    if let plan = session.timeline.visiblePlan {
                        PlanCard(plan: plan, fromBefore: session.timeline.planIsFromBeforeLastMessage).id("plan")
                    }
                    if session.timeline.compacting { CompactingLine().id("compactando") }
                    // Sin herramienta en curso: el modelo piensa desde el último mensaje.
                    if liveWork == nil, status.isRunning, status != .waitingPermission, !session.timeline.compacting,
                       session.timeline.taskQueue?.running != true {
                        LiveActivityRow(activity: .thinking(since: session.timeline.thinkingSince,
                                                         preparing: session.timeline.preparingUndo)).id("pensando")
                    }
                    // El pie: a dónde va «Ir al final» y, en macOS 14, cómo se sabe si estás abajo. Es el margen de
                    // abajo entero: así el final de verdad y el de «Ir al final» son el mismo.
                    Color.clear.frame(height: 33).id(Self.bottomID)
                        .onAppear { if !Self.hasScrollGeometry { atBottom = true } }
                        .onDisappear { if !Self.hasScrollGeometry { atBottom = false } }
                }
                .frame(maxWidth: Theme.column, alignment: .leading)
                .padding(.horizontal, 40).padding(.top, 28)
                .frame(maxWidth: .infinity)
            }
            .followingEnd(follow, atBottom: $atBottom) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            .onChange(of: session.timeline.items.count) {
                // Abierta desde la búsqueda de la barra lateral: al mensaje encontrado, no al final.
                if scrollToSearch(proxy) { return }
                // Como Claude Code y Codex: sólo sigue al final si ya estabas abajo o acabas de escribir.
                // Si subiste a leer, te quedas donde estás y aparece «Ir al final».
                let wrote: Bool
                if case .user = session.timeline.items.last { wrote = true } else { wrote = false }
                let there = Self.hasScrollGeometry ? follow.isFollowing : atBottom
                if AutoScroll.follows(atBottom: there, userJustWrote: wrote) {
                    follow.follow()
                    withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
            }
            .overlay(alignment: .bottom) {
                if !atBottom {
                    Button {
                        follow.follow()
                        withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                        atBottom = true
                    } label: {
                        Label("Ir al final", systemImage: "arrow.down").font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 12).frame(minHeight: 30)
                            .background(Theme.card, in: Capsule())
                            .overlay(Capsule().stroke(Theme.cardBorder))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                    .help("Vuelve al último mensaje y sigue la conversación")
                }
            }
            .onChange(of: session.searchAnchor) { _ = scrollToSearch(proxy) }
            .onReceive(session.board.$destination) {
                guard let id = $0 else { return }
                go(to: id, proxy)
                highlight(id)
            }
            // Al volver a una sesión ya cargada no cambia `items`: hay que llevarla al final aquí.
            .onAppear { if !scrollToSearch(proxy) { proxy.scrollTo(Self.bottomID, anchor: .bottom) } }
            .onChange(of: session.timeline.compacting) { _, compacting in
                guard compacting else { return }
                follow.follow()
                withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
        }
    }

    // MARK: - Métodos privados

    /// Un paso de la miga de pan: con el canvas, lo enseña; sin él, lleva la conversación a donde empieza.
    private func choose(_ step: Int) {
        guard session.board.isOpen else { return session.board.destination = session.timeline.path.item(of: step) }
        session.board.selected = step
        app.showDetails()
    }

    /// Lleva la conversación al mensaje de un resultado de búsqueda. Si la conversación ya está
    /// pintada y no lo tiene (un resultado de una herramienta), se olvida y se queda donde estaba.
    private func scrollToSearch(_ proxy: ScrollViewProxy) -> Bool {
        guard let anchor = session.searchAnchor, !session.timeline.items.isEmpty else { return false }
        session.searchAnchor = nil
        guard let id = session.timeline.itemID(matching: anchor) else { return false }
        go(to: id, proxy)
        return true
    }

    /// Lleva la conversación a un elemento, aunque esté en la parte que no se había pintado, y se queda en él.
    private func go(to id: Int, _ proxy: ScrollViewProxy) {
        follow.stop()
        session.reveal(id)
        DispatchQueue.main.async {
            withAnimation { proxy.scrollTo(id, anchor: .top) }
            if session.board.destination != nil { session.board.destination = nil }
        }
    }

    /// Ilumina un momento el título de un paso. Cerca del final la conversación ya no puede subir más, y sin esto parecía
    /// que pulsarlo no hacía nada.
    private func highlight(_ id: Int) {
        arrived = id
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if arrived == id { arrived = nil }
        }
    }

    /// Lo de antes de una conversación larga, a un clic. Lo que se estaba viendo se queda en su sitio.
    private func earlierButton(_ hidden: Int, before first: Int?, _ proxy: ScrollViewProxy) -> some View {
        Button {
            session.showEarlier()
            if let first { DispatchQueue.main.async { proxy.scrollTo(first, anchor: .top) } }
        } label: {
            Label("Ver los anteriores (\(hidden))", systemImage: "arrow.up").font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 12).frame(minHeight: 30)
                .overlay(Capsule().stroke(Theme.cardBorder))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .help("Las conversaciones largas se abren por el final. Enseña \(min(hidden, ConversationWindow.page)) mensajes y pasos más.")
    }

    private func header(_ terminals: SessionTerminals) -> some View {
        FittingWidth { headerRow(terminals, narrow: $0 < 700) }
            .padding(.horizontal, 24).frame(minHeight: 48).padding(.top, 4)
            .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
            // Las hojas cuelgan de aquí y no de sus botones: heredarían la línea única de la cabecera.
            .sheet(isPresented: $planningQueue) {
                TaskQueueEditor(folder: session.cwd.path) { tasks, mode, parallelism in
                    session.queue(.prepare, tasks: tasks, mode: mode, parallelism: parallelism)
                }
            }
            .sheet(isPresented: $showingBrowserActivity) { BrowserActivityView(store: activityStore) }
    }

    private func headerRow(_ terminals: SessionTerminals, narrow: Bool) -> some View {
        HStack(spacing: 10) {
            plant
            Text(session.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .help(TextPreview.line(session.title, limit: 400))
            Spacer()
            HStack(spacing: 10) { headerButtons(terminals, narrow: narrow) }.inTitleBar()
        }
    }

    @ViewBuilder private func headerButtons(_ terminals: SessionTerminals, narrow: Bool) -> some View {
        let canQueue = session.canSend && !session.timeline.status.isRunning && !session.reviewingCode
            && !session.workingQueue && session.timeline.taskQueue?.finished != false
        headerButton("list.number") { planningQueue = true }
            .help("Preparar una cola de encargos").accessibilityLabel("Cola de encargos")
            .disabled(!canQueue).opacity(canQueue ? 1 : 0.4)
        if let notice { Text(notice).font(.system(size: 12)).foregroundStyle(Theme.warning).lineLimit(1) }
        if session.isDormant { dormantHint(narrow: narrow) }
        if session.browserBackend == "cuybrowser" {
            Label("AlfalfaBrowser", systemImage: "globe").font(.caption).foregroundStyle(Theme.secondary)
                .help("Chromium se abre en su propia ventana, con un perfil de este proyecto.")
        } else if session.browserBackend != "off" {
            BrowserToggle(browser: session.browser, terminals: terminals) { session.openBrowser() }
        }
        TerminalToggle(terminals: terminals)
        headerButton("list.bullet.rectangle") { showingBrowserActivity = true }
            .help("Qué hizo el agente: actividad del navegador en esta sesión")
            .accessibilityLabel("Qué hizo el agente")
        // La carpeta del proyecto, no la del historial de la sesión.
        headerButton("folder") { NSWorkspace.shared.open(session.cwd) }
            .help("Abrir la carpeta del proyecto en Finder (\(Presentation.abbreviate(session.cwd.path)))")
            .accessibilityLabel("Abrir la carpeta del proyecto en Finder")
        DetailsToggle(browser: session.browser, terminals: terminals)
    }

    /// Un icono de la cabecera, igual que el globo, la terminal y el del panel.
    private func headerButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).foregroundStyle(Theme.secondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Lo que la fila `index` enseña de la sesión.
    private func facts(_ items: [TimelineItem], _ index: Int, firstPending: String?, liveWork: Bool,
                       writing: Bool) -> ItemFacts {
        let timeline = session.timeline
        var facts = ItemFacts()
        switch items[index] {
        case let .user(id, _, _):
            facts.time = timeline.userTimes[id]
            facts.canBranch = timeline.userTurns[id] != nil && session.sessionID != nil && !timeline.status.isRunning
        case let .agent(id, _):
            facts.closesRun = closesRun(items, index)
            facts.time = facts.closesRun ? timeline.agentTimes[id] : nil
            facts.writing = writing
        case let .events(id, _):
            facts.step = timeline.path.step(openedAt: id).map {
                ItemFacts.Step(title: $0.title, state: timeline.path.state(of: $0, isWorking: isWorking), isArrival: id == arrived)
            }
            guard liveWork else { break }
            // La edición ya está hecha: lo que espera es el permiso de los diagnósticos, no el del agente.
            let diagnostics = timeline.pendingPermissions.first?.reasons.contains(.swiftDiagnostics) == true
            facts.work = .init(waiting: timeline.status == .waitingPermission, preparing: timeline.preparingUndo,
                               waitingFor: diagnostics ? "los diagnósticos de Swift" : nil)
        case .permission:
            facts.isFirstPending = firstPending.map { isPermission(items[index], $0) } ?? false
        case let .failure(id, _):
            if case .failed = timeline.status { facts.canRetry = session.canSend && id == timeline.lastFailureID }
        default: break
        }
        return facts
    }

    /// Una respuesta del agente que no va seguida de más trabajo: lleva copiar y la hora.
    private func closesRun(_ items: [TimelineItem], _ index: Int) -> Bool {
        guard case .agent = items[index] else { return false }
        guard index + 1 < items.count else { return !session.timeline.status.isRunning }
        switch items[index + 1] {
        case .events, .agent, .permission, .conclusion: return false
        default: return true
        }
    }

    private func isPermission(_ item: TimelineItem, _ id: String) -> Bool {
        if case let .permission(_, request, _) = item { return request.id == id }
        return false
    }
}
