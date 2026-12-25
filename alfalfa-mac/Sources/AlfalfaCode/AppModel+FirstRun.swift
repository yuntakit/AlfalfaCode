import AlfalfaKit
import AppKit

/// Esperando la autorización de un proveedor en el navegador.
struct Connecting: Equatable {
    let provider: String
    /// La URL que se abrió, por si el navegador no se abrió solo.
    var url: URL?
}

/// Empezar sin un modelo que valga: lo que ya hay en el Mac, el plan de ChatGPT y OpenRouter con un clic.
extension AppModel {

    // MARK: - Propiedades

    /// Falta elegir con qué trabajar: el modelo de siempre no se puede usar y el elegido, si lo hay, tampoco.
    var needsModel: Bool { startChecked && StartingModel.isMissing(model, firstRun: firstRun, in: modelIndex) }

    /// Un encargo no puede salir todavía: falta elegir modelo o, recién instalada, se está mirando qué hay en el Mac.
    var mustChooseModel: Bool {
        needsModel || (!startChecked && !choseModel && loadedSessionList && summaries.isEmpty)
    }

    /// Nadie ha elegido modelo y el de siempre no se puede usar: ni se nombra ni se cuenta cómo está su proveedor.
    var hasNoModel: Bool { mustChooseModel && !choseModel }

    /// El modelo del encargo nuevo, tal como se enseña.
    var modelLabel: String { hasNoModel ? "Elige un modelo" : label(for: model) }

    /// Ollama se puede abrir desde aquí: es el de este Mac y tiene su app.
    var canOpenOllama: Bool {
        ["localhost", "127.0.0.1", "::1"].contains(ollamaURL.host() ?? "") && OllamaApp.url != nil
    }

    private var ollamaURL: URL {
        providers.first { $0.id == "ollama" }?.url.flatMap(URL.init) ?? Workspace.ollamaURL()
    }

    private var choseModel: Bool { preferences.defaultModel != nil || model != Presentation.defaultModel }

    // MARK: - Métodos públicos

    /// Los modelos y con qué se puede empezar. Las dos respuestas se aplican a la vez: por separado, la bienvenida
    /// asomaba un momento a quien ya tenía su modelo.
    func loadStart() async {
        async let models: Void = loadModels()
        async let answer = queryFirstRun()
        let (_, value) = await (models, answer)
        firstRun = value
        model = StartingModel.settled(current: model, chosen: choseModel, offered: value?.model, in: modelIndex)
        startChecked = true
    }

    /// Lo primero que elige la persona se queda para los encargos siguientes, también en la terminal.
    func begin(with name: String) {
        defaultModel = name
        firstRun = nil
        let provider = modelIndex.provider(of: name)
        Task { await setDefaultProvider(provider) }
    }

    /// Abre la app de Ollama y espera a que conteste. False si no está instalada o no llegó a contestar.
    func openOllama(toSignIn: Bool = false) async -> Bool {
        guard !openingOllama else { return false }
        providersError = nil
        guard let app = OllamaApp.url else {
            providersError = "No encuentro la app de Ollama. Ábrelo con «ollama serve» en una terminal y vuelve aquí."
            return false
        }
        openingOllama = true
        defer { openingOllama = false }
        OllamaApp.open(app, inFront: toSignIn)
        for _ in 0..<40 {
            if await Workspace.ollamaReachable(at: ollamaURL) {
                await loadStart()
                return true
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        providersError = "Ollama no contesta todavía. Espera a que termine de abrirse e inténtalo otra vez."
        return false
    }

    /// El inicio de sesión lo lleva la propia CLI, en Terminal; al volver a la app se mira otra vez.
    func signInToClaudeCode() async {
        providersError = nil
        guard let executable = ClaudeCodeLaunch.executable() else {
            providersError = "No encuentro Claude Code en este Mac."
            return
        }
        do {
            try await TerminalScript.open(ClaudeCodeLaunch.signIn(executable: executable), named: "Claude Code")
        } catch {
            providersError = "No se pudo abrir Terminal. Ejecuta allí «claude auth login» y vuelve."
        }
    }

    /// `alfalfa --primera-vez --json`; nil si el motor no contesta.
    private func queryFirstRun() async -> FirstRun? {
        guard let launcher else { return nil }
        let messages = try? await AlfalfaProcess.query(launcher: launcher, arguments: ["--primera-vez", "--json"],
                                                       directory: home)
        for case let .firstRun(value) in messages ?? [] { return value }
        return nil
    }

    /// Conecta OpenRouter o el plan de ChatGPT en el navegador (OAuth), sin pegar una clave. Con
    /// `onlyKey` (la hoja de la clave y Ajustes) no cambia el proveedor ni el modelo por defecto; si no
    /// (la bienvenida), se empieza con su modelo recomendado. Devuelve ese modelo, "" si se conectó
    /// sin elegir modelo, o nil si no se conectó.
    @discardableResult
    func connect(_ provider: String, onlyKey: Bool = false) async -> String? {
        guard let launcher, connecting == nil else { return nil }
        let handle = ConnectHandle()
        connectHandle = handle
        connecting = Connecting(provider: provider)
        providersError = nil
        defer {
            if connectHandle === handle {
                connecting = nil
                connectHandle = nil
            }
        }
        do {
            let messages = try await AlfalfaProcess.query(
                launcher: launcher,
                arguments: ["--conectar", provider, onlyKey ? "--solo-clave" : "--dejar-por-defecto", "--json"],
                directory: home,
                progress: { [weak self] message in
                    guard case let .connecting(_, url) = message else { return }
                    Task { @MainActor in
                        guard self?.connectHandle === handle else { return }
                        self?.connecting?.url = URL(string: url)
                    }
                },
                started: { process in handle.started(process) })
            if handle.cancelled { return nil }
            for message in messages {
                if case let .error(text) = message {
                    providersError = text
                    return nil
                }
                if case let .connected(_, chosen) = message {
                    // Antes de releer las listas, que esperan a la red: el encargo que espera ya puede salir.
                    if let chosen {
                        defaultModel = chosen
                        firstRun = nil
                        Task { await reload() }
                        return chosen
                    }
                    await reload()
                    if !onlyKey {
                        providersError = "Se conectó, pero no dio su lista de modelos. Elige uno en el menú de modelo."
                    }
                    return ""
                }
            }
            providersError = "No se completó la conexión con \(providerName(provider))."
        } catch {
            // Cancelar corta el proceso sin salida: eso no es un error que enseñar.
            if !handle.cancelled { providersError = error.localizedDescription }
        }
        return nil
    }

    /// Deja de esperar la autorización (el navegador puede quedarse abierto; no pasa nada).
    /// Si el proceso aún no había arrancado, se para en cuanto arranque.
    func cancelConnect() {
        connectHandle?.cancel()
        connectHandle = nil
        connecting = nil
    }
}

/// La app de Ollama de este Mac.
enum OllamaApp {
    static var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") }

    /// Sin esperar a que macOS la dé por abierta: lo que importa es que su servidor conteste.
    static func open(_ app: URL, inFront: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = inFront
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}

/// El proceso de `--conectar`, que se puede cancelar antes incluso de que arranque.
final class ConnectHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: AlfalfaProcess?
    private var isCancelled = false

    var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    func started(_ process: AlfalfaProcess) {
        lock.lock()
        self.process = process
        let stop = isCancelled
        lock.unlock()
        if stop { process.terminate() }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let running = process
        lock.unlock()
        running?.terminate()
    }
}
