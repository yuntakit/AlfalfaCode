import AlfalfaKit
import AppKit
import Foundation

enum Route: Equatable {
    case new
    case antigravity
    case live(UUID)
    case past(String)
}

struct SidebarRow: Identifiable {
    let id: String
    let title: String
    let status: String
    let tone: Tone
    let route: Route
    let date: Double
    /// La hora de su último mensaje. En una abierta, `date` es ahora, para que vaya la primera.
    var last: Double?
    /// Id de la sesión guardada (las vivas lo tienen en cuanto alfalfa lo anuncia).
    var sessionID: String?
    var folder: String?
    var pinned = false
    var archived = false
    /// Una sesión con turno en marcha no se puede eliminar ni bifurcar.
    var running = false
    /// Lo crecida que está la alfalfa de una sesión abierta (contexto); nil en las guardadas.
    var growth: Double?
    /// El agente que la lanzó, si la persona no la ha continuado.
    var launchedBy: String?
    /// Trabaja en otro proceso y espera una respuesta.
    var waiting = false

    typealias Tone = SessionTone
}

/// Lo que la app enseña de una sesión abierta fuera de su pantalla: la barra lateral y el gasto del mes en
/// Ajustes. Una sesión avisa de todo lo que le pasa, decenas de veces por segundo mientras el agente trabaja;
/// la app entera sólo se repinta si cambia esto.
struct SidebarFace: Equatable {
    var sessionID: String?
    var status: SessionStatus
    /// Por pasos: con menos, la planta de 16 pt no cambia a la vista.
    var growth: Int
    /// En centavos.
    var monthSpent: Double?

    @MainActor init(_ session: LiveSession) {
        sessionID = session.sessionID
        status = session.timeline.status
        growth = Int((session.timeline.plantGrowth * 50).rounded())
        monthSpent = session.timeline.budget.map { ($0.month.spent * 100).rounded() }
    }
}

struct SidebarGroup: Identifiable {
    let folder: String
    let rows: [SidebarRow]
    var title: String?
    var id: String { title ?? folder }
    var name: String { title ?? URL(fileURLWithPath: folder).lastPathComponent }
    /// El apartado de las sesiones que lanzaron otros agentes, y no una carpeta.
    var isAgents: Bool { title == AgentSessions.name }
}

/// El texto de Nuevo encargo; lo observa sólo el cuadro (ver `AppModel.newDraft`).
@MainActor
final class DraftText: ObservableObject {
    @Published var text = ""
}

@MainActor
final class AppModel: ObservableObject {
    @Published var route: Route = .new {
        didSet { releaseParked(leaving: oldValue) }
    }
    @Published private(set) var live: [LiveSession] = []
    /// Sesiones guardadas abiertas con su historial, sin proceso hasta el primer mensaje.
    @Published private(set) var dormant: [String: LiveSession] = [:]
    private var openedAtLaunch = false
    /// Texto que espera en el cuadro de una sesión bifurcada al abrirla.
    var pendingDrafts: [String: String] = [:]
    @Published private(set) var historyError: [String: String] = [:]
    @Published private(set) var summaries: [SessionSummary] = []
    private(set) var loadedSessionList = false
    /// La sesión del aviso con el que macOS abrió la app; se abre al leer la lista.
    var noticeToOpen: String?
    @Published private(set) var models: [ModelInfo] = [] { didSet { modelIndex = ModelIndex(models) } }
    private(set) var modelIndex = ModelIndex()
    /// Un modelo elegido cuyo proveedor no tiene clave: la hoja explica cuál falta y la guarda.
    @Published var keyRequest: KeyRequest?
    /// Lo que trae sin autorizar la carpeta en la que se trabaja (`importFolder`): el atajo de la barra lateral.
    @Published var pendingImports: PendingImports?
    /// La hoja «Revisar y autorizar…» abierta desde la barra lateral o el menú.
    @Published var importReview: ImportReviewRequest?
    /// Con qué se puede empezar, según el motor (`--primera-vez`).
    @Published var firstRun: FirstRun?
    /// Ya se sabe qué modelos hay y si falta elegir uno.
    @Published var startChecked = false
    /// Esperando a que la app de Ollama se abra y conteste.
    @Published var openingOllama = false
    @Published var firstRunGuideChecked = false
    @Published var imageSettingsRequest: UUID?
    /// Esperando a que el usuario autorice en el navegador (`--conectar`).
    @Published var connecting: Connecting?
    var connectHandle: ConnectHandle?
    /// Ollama, OpenAI y Alfalfa, como los cuenta `alfalfa --proveedores --json`.
    @Published private(set) var providers: [ProviderStatus] = []
    @Published private(set) var defaultProvider = "ollama"
    @Published var providersError: String?
    /// El buscador web de los agentes (`alfalfa --buscador --json`); nil hasta leerlo.
    @Published var webSearch: WebSearchSettings?
    @Published var webSearchError: String?
    @Published var installingWebSearch = false
    /// La instalación automática de la librería de búsqueda se intenta una vez por arranque.
    var triedWebSearchInstall = false
    /// Cuota del mes del servicio Alfalfa (GPT-6 Luna y los Flash), si hay código activado.
    @Published private(set) var alfalfaQuotas: [Quota] = []
    @Published private(set) var loadError: String?
    private var sessionsError: String?
    private var modelsError: String?
    @Published var model = Presentation.defaultModel
    @Published var effort = "medium"
    @Published var readOnly = false
    /// Modo de permisos para los encargos nuevos.
    @Published var mode = PermissionMode.auto.rawValue
    /// Lo que se escribe en Nuevo encargo, aparte del modelo: con cada tecla sólo se redibuja el
    /// cuadro. Cuando vivía aquí como @Published, cada letra recalculaba la app entera (el menú de
    /// modelos, la barra lateral, el panel) y se escribía con 50-170 ms de retraso.
    let newDraft = DraftText()
    var draft: String {
        get { newDraft.text }
        set {
            newDraft.text = newValue
            noteDraft(newValue)
        }
    }
    /// Si el encargo tiene texto: lo único del cuadro que necesita el resto de la vista (el botón).
    @Published private(set) var draftHasText = false

    func noteDraft(_ text: String) {
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasText != draftHasText { draftHasText = hasText }
    }
    @Published private(set) var recents: [String]
    @Published var folder: String?
    @Published private(set) var newSnapshot: GitSnapshot?
    @Published private(set) var newOllama: Bool?
    /// «Buscar», abierto en la barra lateral.
    @Published var searching = false
    @Published var search = ""
    /// Resultados de buscar `search` dentro de las conversaciones (`--buscar-sesiones`).
    @Published var contentSearch: SessionSearch?
    @Published var searchingContent = false
    /// Ancla de búsqueda para una sesión guardada que aún no se ha abierto.
    var pendingAnchors: [String: String] = [:]
    @Published var showArchived = false
    @Published var collapsedFolders = Preferences().collapsedFolders {
        didSet { preferences.collapsedFolders = collapsedFolders }
    }
    /// Suben cada vez que algo pide el cursor: el cuadro de escribir y el de «Buscar».
    @Published var composerCalls = 0
    @Published var searchCalls = 0
    @Published var sessionError: String?
    @Published var update: UpdateCheck?
    /// Imágenes del nuevo encargo.
    @Published var draftImages: [URL] = []
    /// «Este modelo no ve imágenes» en el cuadro del encargo nuevo.
    let newImageNotice = ImageNotice()
    private var keyMonitor: Any?
    /// El cuadro (de la sesión o de Nuevo encargo) que tiene el foco: un texto largo pegado ahí se adjunta.
    /// Cada cuadro se apunta con su propia marca y sólo borra la suya: al cambiar de sesión, el cuadro que
    /// se va no le quita el foco al que llega.
    private var focusedComposer: UUID?
    var composerFocused: Bool { focusedComposer != nil }

    func composer(_ id: UUID, focused: Bool) {
        if focused { focusedComposer = id } else if focusedComposer == id { focusedComposer = nil }
    }

    let launcher: URL?
    let home = FileManager.default.homeDirectoryForCurrentUser
    /// Es de la app y no de la ventana: cerrar la ventana no la corta.
    let antigravity = AntigravitySession()
    private static let recentsKey = "recentFolders"

    init() {
        launcher = Launcher.locate()
        recents = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
        applyPreferences()
        if launcher == nil { loadError = AlfalfaError.launcherNotFound.localizedDescription }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
            guard flags.contains(.command), flags.isDisjoint(with: .control), let self else { return event }
            let handled = MainActor.assumeIsolated {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "v": return self.pasteImage()
                case "." where flags == .command: return self.stop(from: event.window)
                case "r" where flags == [.command, .option]: return self.togglePath(from: event.window)
                default: return false
                }
            }
            return handled ? nil : event
        }
        // Un texto largo, también, pero sólo con el foco en el cuadro (en Ajustes u otros campos se pega), y
        // entre por donde entre: ⌘V, Edición → Pegar, clic derecho, arrastrar…
        PasteGuard.install { [weak self] text in
            guard let self, self.composerFocused else { return false }
            return self.attachPasted(text: text)
        }
    }

    /// ⌘V con una imagen (o un archivo copiado en Finder) la adjunta al compositor visible, como en Codex.
    /// También ⇧⌘V y ⌥⇧⌘V y con el bloqueo de mayúsculas puesto.
    private func pasteImage() -> Bool {
        guard let url = ImagePicker.pastedImage() else { return false }
        attachPasted(url)
        return true
    }

    /// Un texto largo pegado en el cuadro se guarda como «Texto pegado ….txt» y se adjunta.
    /// Si no se puede guardar, false y se queda en el cuadro.
    func attachPasted(text: String) -> Bool {
        guard let url = try? Attachments.store(text: text, in: Attachments.directory()) else { return false }
        attachPasted(url)
        return true
    }

    private func attachPasted(_ url: URL) {
        switch route {
        case .new:
            guard allowsImages(model) || !Attachments.isImage(url) else { newImageNotice.show(); return }
            ImagePicker.add([url], to: &draftImages)
        case let .live(id):
            guard let session = session(id) else { return }
            guard allowsImages(session.model) || !Attachments.isImage(url) else { session.imageNotice.show(); return }
            ImagePicker.add([url], to: &session.draftImages)
        case .past, .antigravity: break
        }
    }

    // MARK: - Carga

    /// Todo lo que la app pide al motor al abrirse. Cada consulta es un proceso aparte y la de los modelos
    /// espera a la red: van a la vez, y la barra lateral y la carpeta no esperan a los modelos.
    func reload() async {
        guard launcher != nil else { return }
        async let sessions: Void = loadSessionsAndFolder()
        async let start: Void = loadStart()
        async let providers: Void = loadProvidersAndQuota()
        _ = await (sessions, start, providers)
        // Sin esperar: si falta la librería de búsqueda web, se instala mientras la app sigue.
        Task { await ensureWebSearch() }
    }

    /// Sólo la lista de sesiones: lo único que cambia al abrir, renombrar, archivar o bifurcar una.
    func reloadSessions() async {
        guard let launcher else { return }
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: ["--sesiones", "--json"], directory: home)
            for case let .sessions(rows) in messages { show(rows) }
            sessionsError = nil
        } catch {
            sessionsError = "No se pudieron leer las sesiones: \(error.localizedDescription)"
        }
        showLoadError()
    }

    private func showLoadError() {
        let error = sessionsError ?? modelsError
        if error != loadError { loadError = error }
    }

    /// Una lista igual a la que ya se ve no repinta la app.
    private func show(_ rows: [SessionSummary]) {
        if rows != summaries { summaries = rows }
        loadedSessionList = true
    }

    private func loadSessionsAndFolder() async {
        await reloadSessions()
        // Para revisar la interfaz sin clics: ALFALFA_ABRIR_SESION=ID abre esa sesión al arrancar.
        if let wanted = ProcessInfo.processInfo.environment["ALFALFA_ABRIR_SESION"], !openedAtLaunch,
           summaries.contains(where: { $0.id == wanted }) {
            openedAtLaunch = true
            route = .past(wanted)
        }
        if let wanted = noticeToOpen {
            noticeToOpen = nil
            openFromNotice(wanted)
        }
        if folder == nil { folder = folderChoices.first }
        watchSessions()
        await refreshNewPanel()
    }

    func loadModels() async {
        guard let launcher else { return }
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: ["--modelos", "--json"], directory: home)
            for case let .models(rows) in messages where rows != models { models = rows }
            adoptListedNames()
            modelsError = nil
        } catch {
            models = []
            modelsError = "No se pudo leer la lista de modelos: \(error.localizedDescription)"
        }
        showLoadError()
    }

    private func loadProvidersAndQuota() async {
        await reloadProviders()
        await loadAlfalfaQuota()
    }

    // MARK: - Cambios de fuera

    /// Vigila la carpeta de sesiones del motor: lo que cambia fuera de la app (un encargo lanzado desde la terminal o
    /// un cliente PACAI) se ve sin reabrirla.
    private var sessionsWatcher: SessionsWatcher?
    private var refreshingSessions = false
    private var touchedSessions: Set<String> = []

    private func watchSessions() {
        guard sessionsWatcher == nil, launcher != nil else { return }
        let watcher = SessionsWatcher(latency: 0.5) { [weak self] ids in
            MainActor.assumeIsolated { self?.sessionsChanged(ids) }
        }
        if watcher.start() { sessionsWatcher = watcher }
        AppNotifier.shared.start { [weak self] in self?.waitingSessions ?? [] }
        antigravity.onTurnEnd = { [weak self] in self?.notice(antigravity: $0) }
    }

    /// Las sesiones que esperan tu respuesta: las de esta app y las que trabajan en otro proceso.
    private var waitingSessions: [(id: String, since: Double?, title: String)] {
        let own = live.filter { $0.timeline.status == .waitingPermission }
            .map { (id: $0.id.uuidString, since: Double?.none, title: $0.title) }
        let liveIDs = Set(live.compactMap(\.sessionID))
        let others = summaries.filter { !liveIDs.contains($0.id) }.compactMap { summary in
            summary.waiting.map { (id: summary.id, since: Double?.some($0.since),
                                   title: summary.displayTitle ?? "Sesión \(summary.id)") }
        }
        let antigravity = antigravity.approvals.isEmpty ? []
            : [(id: Self.antigravityNotice, since: Double?.none, title: "Antigravity pide permiso")]
        return own + others + antigravity
    }

    private func sessionsChanged(_ ids: Set<String>) {
        // Lo de las sesiones que esta app tiene en marcha ya llega por su propio proceso.
        let own = Set(live.filter { $0.timeline.status.isActive }.compactMap(\.sessionID))
        let others = ids.subtracting(own)
        guard !others.isEmpty else { return }
        // Al momento, sin esperar a releer la lista: los pasos nuevos de las sesiones abiertas que trabajan fuera.
        for id in others { followExternal(id) }
        touchedSessions.formUnion(others)
        guard !refreshingSessions else { return }
        Task { await refreshSessions() }
    }

    private func followExternal(_ id: String) {
        guard let session = dormant[id], session.runningElsewhere, let log = session.externalLog else { return }
        switch log.read() {
        case let .events(events):
            if !events.isEmpty { session.appendExternal(events) }
        case .restart:
            session.externalLog = nil   // refreshSessions vuelve a cargar el historial entero
        }
    }

    /// Relee la lista (`--sesiones --json`) y el historial de las sesiones guardadas que están abiertas y cambiaron
    /// fuera, en tandas: el motor reescribe su sesión a menudo mientras trabaja.
    private func refreshSessions() async {
        guard let launcher else { return }
        refreshingSessions = true
        defer { refreshingSessions = false }
        while !touchedSessions.isEmpty {
            let touched = touchedSessions
            touchedSessions = []
            guard let messages = try? await AlfalfaProcess.query(launcher: launcher, arguments: ["--sesiones", "--json"],
                                                                 directory: home) else { return }
            for case let .sessions(rows) in messages { show(rows) }
            for (id, session) in dormant where touched.contains(id) {
                guard let summary = summaries.first(where: { $0.id == id }) else { continue }
                let wasRunning = session.runningElsewhere
                session.runningElsewhere = summary.isRunningElsewhere
                session.externalWait = summary.waiting
                if wasRunning || session.runningElsewhere {
                    session.updateExternalSettings(model: summary.model, effort: summary.effort)
                    session.updateExternalTotals(tokens: summary.tokens, cost: summary.cost)
                }
                // Los pasos llegan por la transcripción (`followExternal`). El historial entero, sólo al empezar o
                // terminar fuera (para ver el final y poder continuarla) o si se perdió el hilo de la transcripción.
                if wasRunning != session.runningElsewhere || (session.runningElsewhere && session.externalLog == nil) {
                    await loadHistory(id, into: session, launcher: launcher,
                                      resumable: Presentation.resumable(summary.state))
                }
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    /// El nombre visible de un modelo («GPT-6 Luna - Alfalfa»), o el corto si no está en la lista.
    func label(for name: String) -> String {
        modelIndex.info(for: name)?.label ?? Presentation.shortModel(name)
    }

    /// Los modelos del selector agrupados por proveedor, en el orden de la lista. Los gratis
    /// van aparte, en «Gratis ahora» (`freeGroups`), salvo el elegido.
    var modelGroups: [(provider: String, names: [String])] {
        let names = modelChoices.filter { name in !(info(for: name)?.free ?? false) || name == model }
        var order: [String] = []
        var groups: [String: [String]] = [:]
        for name in names {
            let provider = modelIndex.provider(of: name)
            if groups[provider] == nil { order.append(provider) }
            groups[provider, default: []].append(name)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    func providerName(_ id: String) -> String {
        ModelProvider.name(of: id, listed: providers)
    }

    // MARK: - Proveedores

    func reloadProviders() async {
        _ = await providerCommand(["--proveedores", "--json"])
    }

    /// Guarda una clave, cifrada, a través de `alfalfa`: va por stdin, nunca en los argumentos.
    func saveKey(_ secret: String, for provider: String) async -> Bool {
        let clean = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        let ok = await providerCommand(["--guardar-clave", provider, "--json"], input: clean)
        if ok { await reload() }
        return ok
    }

    func deleteKey(for provider: String) async {
        if await providerCommand(["--borrar-clave", provider, "--json"]) { await reload() }
    }

    func disconnectChatGPT() async {
        let ok = await providerCommand(["--desconectar", "chatgpt", "--json"])
        let notice = providersError
        await reload()
        if !ok { providersError = notice }
    }

    func setURL(_ url: String, for provider: String) async -> Bool {
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = await providerCommand(["--fijar-url", provider, value.isEmpty ? "-" : value, "--json"])
        if ok { await reload() }
        return ok
    }

    /// Ata el código de cortesía a este Mac (clave en el Secure Enclave) y lo guarda cifrado.
    func activate(code: String, url: String) async -> Bool {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let launcher else { return false }
        if !url.isEmpty, url != providers.first(where: { $0.id == "alfalfa" })?.url {
            guard await setURL(url, for: "alfalfa") else { return false }
        }
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: ["--activar-codigo", "--json"],
                                                          directory: home, input: clean)
            for message in messages {
                if case let .error(text) = message { providersError = text; return false }
                if case let .activated(_, quotas, chosen) = message {
                    alfalfaQuotas = quotas
                    providersError = nil
                    await reload()
                    // No había otro proveedor: el código queda por defecto y la app empieza con su modelo.
                    if let chosen {
                        model = chosen
                        defaultModel = chosen
                    }
                    return true
                }
            }
            providersError = "El servicio Alfalfa no confirmó la activación."
        } catch {
            providersError = error.localizedDescription
        }
        return false
    }

    func loadAlfalfaQuota() async {
        guard let launcher, providers.first(where: { $0.id == "alfalfa" })?.configured == true else {
            if !alfalfaQuotas.isEmpty { alfalfaQuotas = [] }
            return
        }
        if let messages = try? await AlfalfaProcess.query(launcher: launcher, arguments: ["--cuota", "--json"],
                                                          directory: home) {
            for case let .quota(rows) in messages where rows != alfalfaQuotas { alfalfaQuotas = rows }
        }
    }

    func setDefaultProvider(_ provider: String) async {
        _ = await providerCommand(["--proveedor-por-defecto", provider, "--json"])
    }

    @discardableResult
    private func providerCommand(_ arguments: [String], input: String? = nil) async -> Bool {
        guard let launcher else { return false }
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: arguments,
                                                          directory: home, input: input)
            for message in messages {
                switch message {
                case let .providers(defaultProvider, rows):
                    if self.defaultProvider != defaultProvider { self.defaultProvider = defaultProvider }
                    if providers != rows { providers = rows }
                    if providersError != nil { providersError = nil }
                    return true
                case let .error(text):
                    providersError = text
                    return false
                default: continue
                }
            }
            return false
        } catch {
            providersError = error.localizedDescription
            return false
        }
    }

    var modelChoices: [String] {
        // Los modelos de embeddings no conversan: no se ofrecen para un chat.
        var names = models.map(\.name).filter { !$0.lowercased().contains("embed") }
        // El de siempre y el elegido salen aunque la lista no los traiga, salvo si ya se sabe que no se pueden usar.
        guard !needsModel else { return names }
        if !names.contains(Presentation.defaultModel) { names.insert(Presentation.defaultModel, at: 0) }
        if !names.contains(modelIndex.listed(model)) { names.insert(model, at: 0) }
        return names
    }

    /// Recientes elegidas por el usuario y carpetas de sesiones anteriores.
    var folderChoices: [String] {
        var seen = Set<String>()
        // Las carpetas en las que trabajó la persona, no las que abrió otro agente.
        let fromSessions = summaries.filter { $0.launchedBy == nil }.sorted { $0.date > $1.date }.compactMap(\.cwd)
        // Sin repetir y hasta tener cinco: mirar en el disco la carpeta de cada sesión sobra.
        let all = (recents + fromSessions).filter { seen.insert($0).inserted }
        var result = Array(all.lazy.filter { FileManager.default.fileExists(atPath: $0) }.prefix(5))
        if let folder, !result.contains(folder) { result.insert(folder, at: 0) }
        return result
    }

    /// Sesiones interrumpidas de la carpeta elegida, las más recientes primero.
    var resumable: [SessionSummary] {
        guard let folder else { return [] }
        return summaries.filter { $0.cwd == folder && Presentation.stored($0.state).tone == .attention }
            .sorted { $0.date > $1.date }.prefix(3).map { $0 }
    }

    // MARK: - Actualización

    /// Compara la versión instalada con la última etiqueta del repositorio de AlfalfaCode.
    func checkForUpdate() {
        // AlfalfaCode.app se actualiza descargando el DMG firmado de la última release.
        if AppUpdater.isPackaged { AppUpdater.shared.checkManually(); return }
        guard let launcher else {
            update = .message(title: "No se pudo buscar", text: AlfalfaError.launcherNotFound.localizedDescription)
            return
        }
        update = .checking
        Task {
            update = await runUpdate(launcher: launcher, arguments: ["--buscar-actualizacion", "--json"]) { info in
                info.available ? .available(info) : .message(title: "AlfalfaCode está al día", text: info.text)
            }
        }
    }

    func installUpdate() {
        guard let launcher else {
            update = .message(title: "No se pudo actualizar", text: AlfalfaError.launcherNotFound.localizedDescription)
            return
        }
        update = .updating
        Task {
            update = await runUpdate(launcher: launcher, arguments: ["--actualizar", "--json"]) { info in
                guard info.updated else { return .message(title: "AlfalfaCode está al día", text: info.text) }
                return .message(title: "AlfalfaCode actualizado",
                                text: info.text + " Cierra y vuelve a abrir la app para usar la versión nueva.")
            }
        }
    }

    private func runUpdate(launcher: URL, arguments: [String],
                           outcome: (UpdateInfo) -> UpdateCheck) async -> UpdateCheck {
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: arguments, directory: home)
            for message in messages {
                if case let .update(info) = message { return outcome(info) }
                if case let .error(text) = message { return .message(title: "No se pudo actualizar", text: text) }
            }
            return .message(title: "No se pudo actualizar", text: "alfalfa no dio respuesta.")
        } catch {
            return .message(title: "No se pudo actualizar", text: error.localizedDescription)
        }
    }

    // MARK: - Carpeta

    func chooseFolder() {
        if let url = pickFolder() { select(folder: url.path) }
    }

    func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Elegir"
        panel.message = "Carpeta de trabajo para el encargo"
        return panel.runModal() == .OK ? panel.url : nil
    }

    func select(folder path: String) {
        folder = path
        recents = ([path] + recents.filter { $0 != path }).prefix(8).map { $0 }
        UserDefaults.standard.set(recents, forKey: Self.recentsKey)
        Task { await refreshNewPanel() }
    }

    /// «Quitar de la lista» (clic derecho en una carpeta de la barra lateral): archiva sus sesiones
    /// (se recuperan con «Mostrar archivadas») y la quita de las recientes. Las que trabajan, las
    /// fijadas y la carpeta en sí no se tocan.
    func removeFromList(_ group: SidebarGroup) {
        let ids = group.rows.filter { !$0.running && !$0.archived }.compactMap(\.sessionID)
        recents.removeAll { $0 == group.folder }
        UserDefaults.standard.set(recents, forKey: Self.recentsKey)
        guard !ids.isEmpty else { return }
        if case let .past(id) = route, ids.contains(id) { route = .new }
        Task { await manage(ids.map { ["--marcar", $0, "archivada", "true"] }) }
    }

    func refreshNewPanel() async {
        guard let folder else { newSnapshot = nil; return }
        async let git = Workspace.snapshot(of: URL(fileURLWithPath: folder))
        async let reachable = Workspace.ollamaReachable()
        let snapshot = await git
        // Mientras se leía, la persona pudo elegir otra carpeta.
        if folder == self.folder, snapshot != newSnapshot { newSnapshot = snapshot }
        let up = await reachable
        if up != newOllama { newOllama = up }
    }

    // MARK: - Sesiones

    func startTask() {
        var task = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if task.isEmpty, !draftImages.isEmpty { task = Attachments.placeholder(for: draftImages.map(\.path)) }
        guard !task.isEmpty, let folder, let launcher else { return }
        select(folder: folder)
        let session = LiveSession(cwd: URL(fileURLWithPath: folder), title: task, resumeID: nil,
                                  model: model, effort: effort, readOnly: readOnly, mode: mode)
        open(session, launcher: launcher, task: task, images: draftImages)
        if mode == PermissionMode.turbo.rawValue { mode = defaultMode.rawValue }
        draft = ""
        draftImages = []
    }

    func startBrainstorm(_ topic: String, moderator: BrainstormParticipant,
                         configuration: BrainstormConfiguration, reference: URL?) -> Bool {
        guard let folder, let launcher, !moderator.model.isEmpty, !topic.isEmpty, topic.count <= 4_000,
              !moderator.isClaudeCode,
              !configuration.participants.contains(where: \.isClaudeCode),
              BrainstormConfiguration.participantRange.contains(configuration.participants.count),
              (configuration.participants.count...BrainstormConfiguration.maximumTurns).contains(configuration.limit)
        else { return false }
        let session = LiveSession(cwd: URL(fileURLWithPath: folder), title: "Lluvia de ideas · " + String(topic.prefix(80)),
                                  resumeID: nil, model: moderator.model, effort: moderator.effort, readOnly: true,
                                  mode: PermissionMode.plan.rawValue, brainstorm: configuration)
        open(session, launcher: launcher, task: topic, images: reference.map { [$0] } ?? [])
        return true
    }

    func startBrainstormPrototype(from room: LiveSession, participant: BrainstormParticipant, reference: URL?) -> Bool {
        guard let launcher, let parent = room.sessionID, let discussion = room.brainstormDiscussion,
              !participant.isClaudeCode, info(for: participant.model)?.missingKey == nil,
              reference == nil || allowsImages(participant.model) else { return false }
        let task = "Idea original:\n" + discussion.idea + "\n\nSíntesis de la sala:\n" + discussion.synthesis
        let title = "Mockups · " + String(discussion.idea.prefix(64))
        let session = LiveSession(cwd: room.cwd, title: title, resumeID: nil, model: participant.model,
                                  effort: participant.effort, readOnly: false, mode: PermissionMode.manual.rawValue,
                                  prototype: true)
        session.parentSessionID = parent
        open(session, launcher: launcher, task: task, images: reference.map { [$0] } ?? [])
        return true
    }

    /// El ejemplo abre su propia sesión de solo lectura y conserva el borrador del compositor.
    @discardableResult
    func startFirstRunTask(_ task: String, in folder: URL, model name: String) -> Bool {
        guard let launcher, (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            return false
        }
        let session = LiveSession(cwd: folder, title: task, resumeID: nil, model: name, effort: effort,
                                  readOnly: true, mode: PermissionMode.plan.rawValue)
        open(session, launcher: launcher, task: task)
        return true
    }

    func resume(_ summary: SessionSummary) {
        guard let launcher, let cwd = summary.cwd else { return }
        if let existing = live.first(where: { $0.sessionID == summary.id && $0.timeline.status.isActive }) {
            route = .live(existing.id)
            return
        }
        let session = LiveSession(cwd: URL(fileURLWithPath: cwd), title: summary.task ?? "Sesión \(summary.id)",
                                  resumeID: summary.id, model: summary.model ?? model,
                                  effort: summary.effort ?? effort, readOnly: readOnly,
                                  mode: summary.mode ?? PermissionMode.auto.rawValue, brainstorm: summary.brainstorm)
        open(session, launcher: launcher, task: nil)
    }

    func startQueue(tasks: [String], mode: String, parallelism: Int) {
        guard let folder, let launcher else { return }
        if self.mode == PermissionMode.turbo.rawValue { self.mode = defaultMode.rawValue }
        let session = LiveSession(cwd: URL(fileURLWithPath: folder), title: "Cola de encargos", resumeID: nil,
                                  model: model, effort: effort, readOnly: readOnly, mode: self.mode)
        open(session, launcher: launcher, task: nil, queue: true)
        session.queue(.prepare, tasks: tasks, mode: mode, parallelism: parallelism, initial: true)
    }

    private func open(_ session: LiveSession, launcher: URL, task: String?, images: [URL] = [], queue: Bool = false) {
        watch(session)
        live.insert(session, at: 0)
        route = .live(session.id)
        session.start(launcher: launcher, task: task, images: images, queue: queue)
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await reloadSessions()
        }
    }

    /// Sigue una sesión: la barra lateral, cuando cambia algo de lo que enseña, y las notas a su sesión padre.
    private func watch(_ session: LiveSession) {
        var shown = SidebarFace(session)
        session.onChange = { [weak self, weak session] in
            guard let self, let session else { return }
            let face = SidebarFace(session)
            guard face != shown else { return }
            shown = face
            self.objectWillChange.send()
        }
        watchFamily(session)
    }

    func session(_ id: UUID) -> LiveSession? { live.first { $0.id == id } }

    /// Como abrir un hilo en Codex: se carga la conversación y el siguiente mensaje abre un
    /// turno nuevo en la misma sesión (`--reanudar ID "mensaje"`).
    func openPast(_ summary: SessionSummary) {
        if let existing = live.first(where: { $0.sessionID == summary.id && $0.timeline.status.isActive }) {
            route = .live(existing.id)
            return
        }
        guard dormant[summary.id] == nil, let launcher, let cwd = summary.cwd, summary.state != "corrupta" else { return }
        let session = LiveSession(cwd: URL(fileURLWithPath: cwd), title: summary.displayTitle ?? "Sesión \(summary.id)",
                                  resumeID: summary.id, model: summary.model ?? model,
                                  effort: summary.effort ?? effort, readOnly: readOnly,
                                  mode: summary.mode ?? PermissionMode.auto.rawValue, brainstorm: summary.brainstorm)
        watch(session)
        session.onWake = { [weak self, weak session] in
            guard let self, let session else { return }
            // Una sesión que ya despertó antes vuelve a despertar al cerrarse su proceso: no se duplica.
            if !self.live.contains(where: { $0 === session }) { self.live.insert(session, at: 0) }
            // Sólo si la estás mirando: la nota de una sesión hija la despierta sin moverte.
            if self.route == .past(summary.id) { self.route = .live(session.id) }
            // Después de la ruta: así `releaseParked` ve que es la misma sesión.
            self.dormant[summary.id] = nil
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await self.reloadSessions()
            }
        }
        dormant[summary.id] = session
        session.pendingDraft = pendingDrafts.removeValue(forKey: summary.id)
        session.searchAnchor = pendingAnchors.removeValue(forKey: summary.id)
        session.runningElsewhere = summary.isRunningElsewhere
        session.externalWait = summary.waiting
        let resumable = Presentation.resumable(summary.state)
        Task { await loadHistory(summary.id, into: session, launcher: launcher, resumable: resumable) }
    }

    private func loadHistory(_ id: String, into session: LiveSession, launcher: URL, resumable: Bool) async {
        // Si trabaja en otro proceso, lo que su transcripción reciba desde ahora se añade paso a paso
        // (`followExternal`); lo que ya traiga el historial se salta por la hora.
        let running = session.runningElsewhere
        let log = SessionLog.url(sessionID: id)
        let start = running ? SessionLog.size(of: log) : 0
        session.externalLog = nil
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: ["--historial", id, "--json"],
                                                          directory: home)
            for case let .history(_, events, wrapUp, context, tokens, cost, failure) in messages {
                if running, session.runningElsewhere {
                    session.externalLog = SessionLogTail(url: log, offset: start, after: events.map(\.time).max() ?? 0)
                }
                var timeline = Timeline(history: events, wrapUp: wrapUp, context: context, tokens: tokens, cost: cost,
                                        running: running, failure: failure)
                for case var .taskQueue(queue) in messages {
                    queue.recover()
                    timeline.taskQueue = queue
                }
                session.restore(timeline,
                                launcher: launcher, resumable: resumable)
                followExternal(id)
                historyError[id] = nil
                return
            }
            for case let .error(text) in messages { historyError[id] = text }
        } catch {
            historyError[id] = error.localizedDescription
        }
        // Sin historial se puede seguir igual: la sesión queda vacía pero continuable.
        session.restore(Timeline(history: [], wrapUp: nil), launcher: launcher, resumable: resumable)
    }

    func shutdown() {
        live.forEach { $0.shutdown() }
        antigravity.disconnect()
    }

    /// Al salir de una sesión se cierra su stdin (de inmediato o al terminar el turno): no quedan procesos huérfanos.
    private func releaseParked(leaving old: Route) {
        guard old != route else { return }
        let left = shownSession(at: old), entered = shownSession(at: route)
        // Al reanudar una sesión guardada cambia la ruta, no la sesión: se queda como estaba.
        if let left, left === entered { return }
        entered?.returned()
        if case let .live(id) = old { session(id)?.leave() }
    }

    /// La sesión abierta de una ruta, con proceso o guardada.
    func shownSession(at route: Route) -> LiveSession? {
        switch route {
        case let .live(id): return session(id)
        case let .past(id): return dormant[id]
        case .new, .antigravity: return nil
        }
    }

    // MARK: - Acciones sobre una sesión (clic derecho)

    /// `alfalfa --marcar ID CAMPO VALOR` y recarga la barra lateral.
    func mark(_ row: SidebarRow, _ field: String, _ value: String) {
        guard let id = row.sessionID else { return }
        Task { await manage(["--marcar", id, field, value]) }
    }

    func mark(_ row: SidebarRow, _ field: String, _ value: Bool) {
        mark(row, field, String(value))
    }

    func rename(_ row: SidebarRow, to title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        mark(row, "titulo", clean == row.title ? "" : clean)
    }

    func trash(_ row: SidebarRow) { trash([row]) }

    /// Manda a la Papelera todas las sesiones de una carpeta, menos las que están trabajando.
    func trashAll(_ group: SidebarGroup) { trash(group.rows) }

    private func trash(_ rows: [SidebarRow]) {
        var ids: [String] = []
        for row in rows where !row.running {
            guard let id = row.sessionID else { continue }
            ids.append(id)
            if case let .live(uuid) = row.route, let session = session(uuid) {
                session.shutdown(interrupt: false)
                live.removeAll { $0.id == uuid }
            }
            if route == row.route { route = .new }
        }
        Task { await manage(ids.map { ["--eliminar-sesion", $0] }) }
    }

    /// Crea la sesión bifurcada desde el último turno terminado y la abre, lista para otra indicación.
    func fork(_ row: SidebarRow) {
        guard let id = row.sessionID, !row.running else { return }
        fork(sessionID: id, turn: nil, draft: nil)
    }

    /// Bifurca hasta el final de `turn` (o el último terminado) y abre la copia dormida, con
    /// `draft` en el cuadro: así se vuelve a un mensaje para cambiarlo o se prueba otro camino.
    func fork(sessionID id: String, turn: String?, draft: String?) {
        Task {
            // Entre turnos el proceso sigue abierto y guarda el cerrojo: se cierra antes de copiar.
            if let open = live.first(where: { $0.sessionID == id }), !(await open.releaseProcess()) {
                sessionError = "La sesión está trabajando; espera a que termine el turno para volver o bifurcar."
                return
            }
            var arguments = ["--solo-bifurcar", id]
            if let turn { arguments += ["--turno", turn] }
            guard let messages = await manage(arguments) else { return }
            for case let .sessionChanged(newID, _) in messages {
                if let draft { pendingDrafts[newID] = draft }
                route = .past(newID)
            }
        }
    }

    /// Volver al primer mensaje de una sesión: un encargo nuevo en la misma carpeta con ese texto.
    func restart(in folder: URL, with text: String) {
        newChat(in: folder)
        draft = text
    }

    /// La fila de la barra lateral de una sesión abierta, para las órdenes con «/».
    func row(for session: LiveSession) -> SidebarRow? {
        guard let id = session.sessionID else { return nil }
        return groups.flatMap(\.rows).first { $0.sessionID == id }
    }

    // MARK: - Chats de la app de Ollama

    /// Títulos y recuentos de los chats de Ollama; el contenido sólo se lee al cargar uno.
    func ollamaChats() async -> (chats: [OllamaChat], error: String?) {
        guard let launcher else { return ([], "No se encuentra la orden alfalfa.") }
        do {
            let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: ["--chats-ollama", "--json"],
                                                          directory: home)
            for case let .ollamaChats(rows) in messages { return (rows, nil) }
            for case let .error(text) in messages { return ([], text) }
            return ([], "Ollama no devolvió la lista de chats.")
        } catch {
            return ([], error.localizedDescription)
        }
    }

    /// Copia el chat en una sesión nueva de la carpeta elegida y la abre lista para seguir.
    func importOllama(_ chat: OllamaChat) async -> String? {
        guard let launcher else { return "No se encuentra la orden alfalfa." }
        guard let folder else { return "Elige antes la carpeta donde trabajará la sesión." }
        do {
            let messages = try await AlfalfaProcess.query(
                launcher: launcher, arguments: ["--importar-ollama", chat.id, "--esfuerzo", effort, "--json"],
                directory: URL(fileURLWithPath: folder))
            for case let .error(text) in messages { return text }
            for case let .sessionChanged(id, _) in messages {
                await reloadSessions()
                route = .past(id)
                return nil
            }
            return "No se pudo cargar el chat."
        } catch {
            return error.localizedDescription
        }
    }

    /// `/nuevo`: la pantalla de encargo nuevo con la misma carpeta.
    func newChat(in folder: URL) {
        select(folder: folder.path)
        route = .new
    }

    @discardableResult
    func manage(_ arguments: [String]) async -> [AlfalfaMessage]? {
        await manage([arguments]).first ?? nil
    }

    /// Varias órdenes, una detrás de otra, y al final una sola lectura de la lista.
    @discardableResult
    func manage(_ batch: [[String]]) async -> [[AlfalfaMessage]?] {
        guard let launcher, !batch.isEmpty else { return [] }
        var results: [[AlfalfaMessage]?] = []
        for arguments in batch {
            do {
                let messages = try await AlfalfaProcess.query(launcher: launcher, arguments: arguments, directory: home)
                for case let .error(text) in messages { sessionError = text }
                results.append(messages)
            } catch {
                sessionError = error.localizedDescription
                results.append(nil)
            }
        }
        await reloadSessions()
        return results
    }

    // MARK: - Barra lateral

    var groups: [SidebarGroup] {
        var rows: [String: [SidebarRow]] = [:]
        let liveIDs = Set(live.compactMap(\.sessionID))
        let byID = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for session in live {
            rows[session.cwd.path, default: []].append(row(for: session, stored: session.sessionID.flatMap { byID[$0] }))
        }
        for summary in summaries where !liveIDs.contains(summary.id) {
            let (label, tone) = Presentation.stored(summary.state, waiting: summary.waiting)
            rows[summary.cwd ?? "Sin carpeta", default: []].append(
                SidebarRow(id: summary.id, title: summary.displayTitle ?? "Sesión \(summary.id)", status: label,
                           tone: tone, route: .past(summary.id), date: summary.date,
                           last: summary.date > 0 ? summary.date : nil,
                           sessionID: summary.id,
                           folder: summary.cwd, pinned: summary.pinned, archived: summary.archived,
                           launchedBy: summary.launchedBy, waiting: summary.waiting != nil))
        }
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        func keep(_ row: SidebarRow) -> Bool {
            (showArchived || !row.archived) && (query.isEmpty || row.title.lowercased().contains(query))
        }
        let all = rows.values.flatMap { $0 }
        let pinned = all.filter { $0.pinned && keep($0) }.sorted { $0.date > $1.date }
        func group(_ folder: String, _ items: [SidebarRow], title: String? = nil) -> SidebarGroup {
            SidebarGroup(folder: folder, rows: items.filter { !$0.pinned && keep($0) }.sorted { $0.date > $1.date },
                         title: title)
        }
        // Lo que lanzó otro agente no es un proyecto: va junto, en su apartado.
        let agents = group(AgentSessions.name, all.filter { $0.launchedBy != nil }, title: AgentSessions.name)
        let folders = (rows.map { folder, items in group(folder, items.filter { $0.launchedBy == nil }) } + [agents])
            .filter { !$0.rows.isEmpty }
            .sorted { ($0.rows.first?.date ?? 0) > ($1.rows.first?.date ?? 0) }
        return (pinned.isEmpty ? [] : [SidebarGroup(folder: "", rows: pinned, title: "Fijadas")]) + folders
    }

    private func row(for session: LiveSession, stored: SessionSummary?) -> SidebarRow {
        let status = session.timeline.status
        let tone: SidebarRow.Tone
        switch status {
        case .waitingPermission: tone = .attention
        case .interrupted: tone = .attention
        case .failed: tone = .problem
        case .completed: tone = .done
        case .idle: tone = .done
        case .blocked: tone = .attention
        default: tone = .working
        }
        return SidebarRow(id: session.id.uuidString, title: stored?.title ?? session.title, status: status.label,
                          tone: tone, route: .live(session.id), date: Date().timeIntervalSince1970,
                          last: session.timeline.lastMessageTime,
                          sessionID: session.sessionID, folder: session.cwd.path, pinned: stored?.pinned ?? false,
                          archived: stored?.archived ?? false, running: status.isRunning,
                          growth: session.timeline.plantGrowth)
    }
}

enum CodeActionsShell {
    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

// MARK: - Sesiones propuestas

extension AppModel {
    /// «Nueva sesión» de una tarjeta de `propose_session`, como en Claude Code: empieza el encargo en
    /// la misma carpeta, con el modelo y el esfuerzo elegidos en la hoja. Si usaba Turbo,
    /// la nueva empieza con el modo por defecto. Sale en la barra lateral sin cambiar de pantalla.
    /// Va aquí porque `live` sólo se cambia desde este archivo.
    @discardableResult
    func startProposed(_ proposal: SessionProposal, from parent: LiveSession, model: String, effort: String) -> Bool {
        guard let launcher else { return false }
        let session = LiveSession(cwd: parent.cwd, title: proposal.title, resumeID: nil, model: model,
                                  effort: effort, readOnly: parent.readOnly,
                                  mode: parent.mode == PermissionMode.turbo.rawValue ? defaultMode.rawValue : parent.mode)
        session.parentSessionID = parent.sessionID
        watch(session)
        live.insert(session, at: 0)
        session.start(launcher: launcher, task: proposal.task)
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await reloadSessions()
        }
        return true
    }
}

extension FolderMenu {
    static func applies(to group: SidebarGroup) -> Bool { applies(folder: group.folder, title: group.title) }
}
