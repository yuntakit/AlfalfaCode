import AlfalfaKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @StateObject private var antigravity = AntigravitySession()
    /// Arrastrando el borde, entre 200 y 420 pt; se recuerda entre aperturas.
    @AppStorage(Preferences.Key.sidebarWidth) private var storedWidth = SidebarWidth.standard
    private var sidebarWidth: Binding<Double> {
        Binding(get: { SidebarWidth.clamp(storedWidth) }, set: { storedWidth = SidebarWidth.clamp($0) })
    }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: sidebarWidth.wrappedValue)
            Divider().overlay(Theme.border)
                .overlay { SidebarResizeHandle(width: sidebarWidth) }
                .zIndex(1)
            switch model.route {
            case .new:
                NewTaskView()
            case .antigravity:
                AntigravityView(session: antigravity)
            case .live, .past:
                OpenSessionView()
            }
        }
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .overlay(alignment: .top) { TitleBarArea().frame(height: 28) }
        .ignoresSafeArea(.container, edges: .top)
        .modifier(UpdateAlert())
        .sheet(item: $model.keyRequest) { request in KeySheet(request: request) }
        .onAppear(perform: openSettingsIfRequested)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            antigravity.disconnect()
        }
    }

    // MARK: - Métodos privados

    private func openSettingsIfRequested() {
        guard let section = SettingsSection.requestedAtLaunch() else { return }
        UserDefaults.standard.set(section.rawValue, forKey: Preferences.Key.section)
        openSettings()
    }
}

// MARK: - Barra lateral

/// El borde de la barra lateral, como en Claude Code: se arrastra para ensancharla o
/// estrecharla, con el cursor de redimensionar; doble clic vuelve al ancho de siempre.
struct SidebarResizeHandle: View {
    @Binding var width: Double
    @State private var start: Double?

    var body: some View {
        Color.clear
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let origin = start ?? width
                        start = origin
                        width = SidebarWidth.dragged(from: origin, by: drag.translation.width)
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { width = SidebarWidth.standard }
            .help("Arrastra para cambiar el ancho de la barra lateral; doble clic para volver al de siempre")
            .accessibilityElement()
            .accessibilityLabel("Ancho de la barra lateral")
            .accessibilityValue("\(Int(width)) puntos")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: width = SidebarWidth.clamp(width + 20)
                case .decrement: width = SidebarWidth.clamp(width - 20)
                @unknown default: break
                }
            }
    }
}

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @State private var collapsed: Set<String> = []
    /// Lo que lanzan otros agentes nace plegado: una línea, con cuántas hay.
    @AppStorage("barra.agentes.abierto") private var agentsOpen = false
    @State private var searching = false
    @State private var showingClaudeCode = false
    @State private var renaming: SidebarRow?
    @State private var newTitle = ""
    @State private var trashing: SidebarRow?
    @State private var removing: SidebarGroup?
    @State private var emptying: SidebarGroup?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                sidebarButton("plus", "Nuevo encargo", selected: model.route == .new) { model.route = .new }
                sidebarButton("terminal", "Antigravity", selected: model.route == .antigravity) {
                    model.route = .antigravity
                }
                sidebarButton("terminal", "Claude Code", selected: showingClaudeCode) {
                    showingClaudeCode = true
                }
                sidebarButton("magnifyingglass", "Buscar", selected: searching) {
                    searching.toggle()
                    if !searching { model.search = ""; model.contentSearch = nil }
                }
                // Sólo si la carpeta en la que se trabaja trae algo sin autorizar: abre «Revisar y autorizar…».
                if let pending = model.pendingImports, let title = ImportReview.shortcutTitle(pending.items) {
                    sidebarButton("puzzlepiece.extension", title, selected: model.importReview != nil,
                                  tint: Theme.warning) { model.reviewImports() }
                        .help(ImportReview.headline(pending.items) + " en " + pending.folder.lastPathComponent
                              + ". Revisar y autorizar (⇧⌘I)")
                        .accessibilityLabel(ImportReview.headline(pending.items) + ". Revisar y autorizar")
                }
                if searching {
                    TextField("Buscar sesiones", text: $model.search)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.cardBorder))
                        .padding(.top, 4)
                    Toggle("Mostrar archivadas", isOn: $model.showArchived)
                        .toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 10).padding(.top, 5)
                }
            }
            .padding(.horizontal, 12).padding(.top, 46).padding(.bottom, 14)
            Divider().overlay(Theme.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if searching { ContentSearchResults() }
                    if !model.groups.isEmpty {
                        Text("Encargos").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 10).padding(.top, 12)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(model.groups) { group in
                        Button { toggle(group) } label: { groupTitle(group) }
                        .buttonStyle(.plain)
                        .accessibilityValue(isCollapsed(group) ? "plegada" : "abierta")
                        .help(group.isAgents ? "Encargos que lanzaron otros agentes o programas. Al continuar uno, pasa a su carpeta."
                              : group.folder)
                        .contextMenu { DeferredMenu { folderMenu(for: group) } }
                        if !isCollapsed(group) {
                            // Las sesiones hijas (propose_session) van debajo de su padre, con sangría.
                            ForEach(nested(group.rows), id: \.row.id) { item in
                                sessionRow(item.row).contextMenu { DeferredMenu { menu(for: item.row) } }
                                    .padding(.leading, CGFloat(item.depth) * 14)
                                    .overlay(alignment: .leading) { childMark(item.depth) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
            Spacer(minLength: 0)
            SidebarFooter()
        }
        .background(Theme.sidebar)
        .task(id: model.search) { await model.searchContent(searching ? model.search : "") }
        .task(id: model.importFolder?.path) { await model.refreshPendingImports() }
        .sheet(isPresented: $showingClaudeCode) {
            ClaudeCodeSheet(folder: model.importFolder ?? model.folder.map { URL(fileURLWithPath: $0) }) { family, effort in
                model.model = ModelProvider.claudeCode + "/" + (family?.rawValue ?? "default")
                if let effort { model.effort = effort.rawValue }
                model.route = .new
            }
        }
        .sheet(item: $model.importReview) { request in
            ImportReviewSheet(folder: request.folder).environmentObject(model)
        }
        .alert("Renombrar sesión", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Título", text: $newTitle)
            Button("Renombrar") { if let row = renaming { model.rename(row, to: newTitle) }; renaming = nil }
            Button("Cancelar", role: .cancel) { renaming = nil }
        } message: {
            Text("Déjalo vacío para volver al encargo original.")
        }
        .alert("¿Mover la sesión a la Papelera?", isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
               presenting: trashing) { row in
            Button("Mover a la Papelera", role: .destructive) { model.trash(row); trashing = nil }
            Button("Cancelar", role: .cancel) { trashing = nil }
        } message: { row in
            let title = row.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let preview = title.count > 120 ? String(title.prefix(120)) + "…" : title
            Text("«\(preview)» desaparece de AlfalfaCode. Puedes recuperarla desde la Papelera mientras no la vacíes.")
        }
        .alert(removing?.isAgents == true ? "¿Archivar los encargos de otros agentes?" : "¿Quitar la carpeta de la lista?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { group in
            Button(group.isAgents ? "Archivar" : "Quitar de la lista") { model.removeFromList(group); removing = nil }
            Button("Cancelar", role: .cancel) { removing = nil }
        } message: { group in
            let sessions = group.rows.filter { !$0.running && !$0.archived }.count
            let running = group.rows.filter(\.running).count
            Text(group.isAgents ? AgentSessions.archiveMessage(sessions: sessions, running: running)
                 : FolderMenu.removalMessage(name: group.name, sessions: sessions, running: running))
        }
        .alert("¿Eliminar todas las sesiones?", isPresented: Binding(get: { emptying != nil },
                                                                     set: { if !$0 { emptying = nil } }),
               presenting: emptying) { group in
            Button("Mover a la Papelera", role: .destructive) { model.trashAll(group); emptying = nil }
            Button("Cancelar", role: .cancel) { emptying = nil }
        } message: { group in
            Text(FolderMenu.trashAllMessage(name: group.name, sessions: trashable(group),
                                            running: group.rows.filter(\.running).count))
        }
        .alert("No se pudo cambiar la sesión", isPresented: Binding(get: { model.sessionError != nil },
                                                                     set: { if !$0 { model.sessionError = nil } })) {
            Button("Aceptar", role: .cancel) { model.sessionError = nil }
        } message: {
            Text(model.sessionError ?? "")
        }
    }

    /// Menú de clic derecho de una sesión, como el de Codex.
    @ViewBuilder private func menu(for row: SidebarRow) -> some View {
        if row.sessionID != nil {
            Button { newTitle = row.title; renaming = row } label: { Label("Renombrar", systemImage: "pencil") }
            Button { model.mark(row, "fijada", !row.pinned) } label: {
                Label(row.pinned ? "Dejar de fijar" : "Fijar", systemImage: row.pinned ? "pin.slash" : "pin")
            }
            Divider()
            Button { model.fork(row) } label: { Label("Bifurcar desde el último turno", systemImage: "arrow.triangle.branch") }
                .disabled(row.running)
            Menu {
                Button("Id de la sesión") { model.copy(row.sessionID ?? "") }
                if let folder = row.folder { Button("Ruta de la carpeta") { model.copy(folder) } }
                Button("Orden para reanudar") { model.copy(model.resumeCommand(row)) }
            } label: { Label("Copiar", systemImage: "doc.on.doc") }
            if let folder = row.folder {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true)) } label: {
                    Label("Mostrar en Finder", systemImage: "folder")
                }
                .disabled(!FileManager.default.fileExists(atPath: folder))
            }
            if let history = model.sessionFolder(row) {
                Button { NSWorkspace.shared.activateFileViewerSelecting([history]) } label: {
                    Label("Mostrar historial en Finder", systemImage: "clock.arrow.circlepath")
                }
            }
            Divider()
            Button { model.mark(row, "archivada", !row.archived) } label: {
                Label(row.archived ? "Desarchivar" : "Archivar", systemImage: "archivebox")
            }
            Button(role: .destructive) { trashing = row } label: { Label("Mover a la Papelera", systemImage: "trash") }
                .disabled(row.running)
        } else {
            Text("La sesión todavía está empezando")
        }
    }

    /// Clic derecho en el título de una carpeta: lo que se hace con el proyecto entero.
    @ViewBuilder private func folderMenu(for group: SidebarGroup) -> some View {
        if FolderMenu.applies(to: group) {
            let url = URL(fileURLWithPath: group.folder, isDirectory: true)
            let exists = FileManager.default.fileExists(atPath: group.folder)
            Button { model.newChat(in: url) } label: { Label("Nuevo encargo aquí", systemImage: "plus") }
                .disabled(!exists)
            Divider()
            Menu {
                Button("Nombre") { model.copy(group.name) }
                Button("Ruta") { model.copy(group.folder) }
            } label: { Label("Copiar", systemImage: "doc.on.doc") }
            Button { NSWorkspace.shared.open(url) } label: { Label("Mostrar en Finder", systemImage: "folder") }
                .disabled(!exists)
            Button { model.importReview = ImportReviewRequest(folder: url) } label: {
                Label("Revisar lo importado…", systemImage: "puzzlepiece.extension")
            }
            .disabled(!exists)
            Divider()
            Button { removing = group } label: { Label("Quitar de la lista…", systemImage: "archivebox") }
            trashAllButton(group)
        } else if group.isAgents {
            Button { removing = group } label: { Label("Archivar todas…", systemImage: "archivebox") }
            trashAllButton(group)
        }
    }

    private func trashAllButton(_ group: SidebarGroup) -> some View {
        let count = trashable(group)
        // En los menús de macOS el rol destructivo no pinta el texto: el rojo va en el propio texto.
        return Button(role: .destructive) { emptying = group } label: {
            Label { Text("Eliminar todas las sesiones (\(count))…").foregroundStyle(Theme.danger) }
                icon: { Image(systemName: "trash") }
        }
        .disabled(count == 0)
    }

    private func title(of group: SidebarGroup) -> String {
        guard group.isAgents else { return group.name }
        return AgentSessions.title(count: group.rows.count, working: group.rows.filter { $0.tone == .working }.count,
                                   waiting: group.rows.filter(\.waiting).count)
    }

    /// Al buscar, el apartado de los agentes se abre: si no, lo encontrado no se vería.
    private func isCollapsed(_ group: SidebarGroup) -> Bool {
        group.isAgents ? !agentsOpen && model.search.isEmpty : collapsed.contains(group.folder)
    }

    private func toggle(_ group: SidebarGroup) {
        if group.isAgents {
            agentsOpen.toggle()
        } else if collapsed.contains(group.folder) {
            collapsed.remove(group.folder)
        } else {
            collapsed.insert(group.folder)
        }
    }

    /// Las sesiones de la carpeta que se pueden mandar a la Papelera: todas menos las que trabajan.
    private func trashable(_ group: SidebarGroup) -> Int {
        group.rows.filter { $0.sessionID != nil && !$0.running }.count
    }

    private func groupTitle(_ group: SidebarGroup) -> some View {
        HStack(spacing: 6) {
            Text(title(of: group)).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold))
                .rotationEffect(.degrees(isCollapsed(group) ? -90 : 0))
                .accessibilityHidden(true)
        }
        .font(.system(size: 13)).foregroundStyle(Theme.secondary)
        .padding(.leading, 16).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 3)
        .contentShape(Rectangle())
    }

    private func sidebarButton(_ symbol: String, _ title: String, selected: Bool, tint: Color? = nil,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 20).foregroundStyle(tint ?? Theme.text)
                Text(title).font(.system(size: 15)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(minHeight: 36)
            .background(selected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sessionRow(_ row: SidebarRow) -> some View {
        Button { model.route = row.route } label: {
            HStack(spacing: 10) {
                Group {
                    if row.growth != nil || row.tone == .working {
                        // Las sesiones abiertas llevan su alfalfa, del color del estado: se mece
                        // despacio mientras trabaja y crece con el contexto. La que trabaja en otro
                        // proceso lleva la hoja suelta.
                        AlfalfaActivityIcon(phase: row.tone == .working ? .thinking : .done, size: 16,
                                            tint: color(row.tone))
                            .environment(\.alfalfaGrowth, row.growth)
                    } else {
                        // Un punto que late (`symbolEffect`) recolocaba la ventana en cada fotograma: con una
                        // sesión trabajando en otro proceso, la app gastaba del 8 al 15 % de CPU en reposo.
                        Circle().fill(color(row.tone)).frame(width: 9, height: 9).accessibilityHidden(true)
                    }
                }
                .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.system(size: 14)).lineLimit(1).truncationMode(.tail)
                    if let agent = row.launchedBy {
                        Text(AgentSessions.caption(folder: row.folder, launchedBy: agent))
                            .font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    }
                }
                // Sin un hueco detrás: el título llega hasta el borde de la fila.
                .frame(maxWidth: .infinity, alignment: .leading)
                if row.tone.needsText(withoutColor: withoutColor, reduceMotion: reduceMotion) {
                    Text(row.status == "Interrumpida · se puede reanudar" ? "interrumpida" : row.status)
                        .font(.system(size: 11.5)).lineLimit(1).fixedSize()
                        // El verde del punto, como letra, no se lee en la fila elegida (3,8:1).
                        .foregroundStyle(row.tone == .done ? Theme.alfalfa : color(row.tone))
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 16).padding(.trailing, 10).frame(minHeight: row.launchedBy == nil ? 32 : 44)
            .background(model.route == row.route ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(row.status)
        .accessibilityValue(row.status)
    }

    private func color(_ tone: SidebarRow.Tone) -> Color {
        switch tone {
        case .working: return Theme.alfalfa
        case .attention: return Theme.warning
        case .done: return Theme.done
        case .problem: return Theme.danger
        case .idle: return Theme.muted
        }
    }
}

// MARK: - Sesiones hijas

extension SidebarView {
    private func nested(_ rows: [SidebarRow]) -> [(row: SidebarRow, depth: Int)] {
        SessionFamily.nest(rows, id: \.sessionID, parent: model.parentID(of:))
    }

    /// Una raya fina que baja del punto de la madre hasta cada hija, como la de las sesiones de Claude.
    @ViewBuilder private func childMark(_ depth: Int) -> some View {
        if depth > 0 {
            Rectangle().fill(Theme.border).frame(width: 1)
                .padding(.leading, CGFloat(depth) * 14 + 10).padding(.vertical, 5)
                .accessibilityHidden(true)
        }
    }
}

/// Un menú de clic derecho que se monta al abrirlo. `contextMenu` prepara su contenido con cada repintado
/// de la fila, y el de una sesión mira en el disco si su carpeta sigue ahí.
private struct DeferredMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

// MARK: - Sesión anterior

/// La sesión de la ruta, viva o guardada, en la misma vista: al reanudar una guardada con un mensaje sólo
/// cambia la ruta, y reconstruir la pantalla de una conversación larga la dejaba segundos sin responder.
struct OpenSessionView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if let session = model.shownSession(at: model.route) {
                SessionView(session: session, notice: savedID.flatMap { model.historyError[$0] }).id(session.id)
            } else if let savedID {
                PastSessionInfo(summaryID: savedID)
            } else {
                NewTaskView()
            }
        }
        .task(id: savedID) {
            if let savedID, let summary = model.summaries.first(where: { $0.id == savedID }) { model.openPast(summary) }
        }
    }

    private var savedID: String? {
        if case let .past(id) = model.route { return id }
        return nil
    }
}

struct PastSessionInfo: View {
    @EnvironmentObject private var model: AppModel
    let summaryID: String

    var body: some View {
        if let summary = model.summaries.first(where: { $0.id == summaryID }) {
            let (label, _) = Presentation.stored(summary.state, waiting: summary.waiting)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        LeafIcon()
                        Text(summary.task ?? "Sesión \(summary.id)").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    }
                    Text(label).foregroundStyle(summary.isRunningElsewhere ? Theme.secondary : Theme.warning)
                    Text(Presentation.abbreviate(summary.cwd ?? "")).font(Theme.mono).foregroundStyle(Theme.secondary)
                    Text("\(Presentation.shortModel(summary.model ?? "—")) · \(Presentation.effortLabel(summary.effort ?? "—")) · \(summary.tokens) tokens"
                         + (summary.cost.map { " · " + CatalogFormat.cost($0) + " estimado" } ?? ""))
                        .foregroundStyle(Theme.muted)
                    if Presentation.resumable(summary.state), summary.cwd != nil {
                        Button { model.resume(summary) } label: {
                            Label("Reanudar", systemImage: "arrow.clockwise").fontWeight(.semibold)
                                .padding(.horizontal, 16).frame(minHeight: 36)
                                .background(Theme.light, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(Theme.dark)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 40).padding(.top, 48)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                Divider().overlay(Theme.border)
                if let cwd = summary.cwd {
                    SidePanel(folder: cwd, snapshot: nil, ollama: nil, timeline: nil)
                        .frame(width: Theme.panelWidth)
                }
            }
        } else {
            Color.clear
        }
    }
}

// MARK: - Búsqueda en las conversaciones

/// Los mensajes de las sesiones guardadas que tienen lo buscado (`alfalfa --buscar-sesiones`), debajo
/// del cuadro de búsqueda. Al pulsar uno se abre su sesión en ese mensaje.
struct ContentSearchResults: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let query = model.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.count >= SessionSearch.minimumLength {
            VStack(alignment: .leading, spacing: 2) {
                Text("En las conversaciones").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 4)
                if let found = model.contentSearch, found.query == query {
                    if found.hits.isEmpty {
                        note(model.searchingContent ? "Buscando…" : "Ningún mensaje lo menciona.")
                    }
                    ForEach(found.hits) { hit in row(hit) }
                    if !found.upToDate { note("Aún se están indexando sesiones antiguas.") }
                } else {
                    note("Buscando…")
                }
                Divider().overlay(Theme.border).padding(.horizontal, 10).padding(.vertical, 6)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.horizontal, 10).padding(.bottom, 4)
    }

    private func row(_ hit: SessionSearchHit) -> some View {
        Button { model.open(hit) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).lineLimit(1).truncationMode(.tail)
                Text(hit.fragment.split(whereSeparator: \.isNewline).joined(separator: " "))
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2)
                Text(hit.roleLabel + (hit.external ? " · de fuera" : "") + (hit.date > 0 ? " · "
                    + Date(timeIntervalSince1970: hit.date).formatted(date: .abbreviated, time: .shortened) : ""))
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hit.folder.map { Presentation.abbreviate($0) } ?? hit.title)
    }
}
