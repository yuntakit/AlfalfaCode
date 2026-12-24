import AlfalfaKit
import AppKit
import SwiftUI

final class AppDelegate: NSObject {
    var model: AppModel?

    /// Carga el icono empaquetado y conserva el dibujo como respaldo.
    @MainActor private static func icon() -> NSImage? {
        // En AlfalfaCode.app el icono está en Contents/Resources. `Bundle.module` busca su
        // carpeta de recursos junto al .app o en la ruta donde se compiló, y si no la encuentra
        // cierra la app: en el Mac de otra persona no existe ninguna de las dos.
        if Bundle.main.bundleURL.pathExtension == "app" {
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
               let image = NSImage(contentsOf: url) {
                return image
            }
            return fallbackIcon()
        }
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return fallbackIcon()
    }

    @MainActor private static func fallbackIcon() -> NSImage? {
        let view = ZStack {
            RoundedRectangle(cornerRadius: 110).fill(Theme.sidebar)
            LeafShape().stroke(Theme.alfalfa, style: StrokeStyle(lineWidth: 34, lineCap: .round, lineJoin: .round))
                .frame(width: 560, height: 560)
        }
        .frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.nsImage
    }
}

// MARK: - NSApplicationDelegate

extension AppDelegate: NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.applicationIconImage = Self.icon()
        AppNotifier.shared.listen { [weak self] id in self?.model?.openFromNotice(id) }
    }

    /// Cerrar la ventana no corta a los agentes: si hay alguno trabajando, la app sigue en el Dock y un clic en su
    /// icono la vuelve a abrir. Sin nada en marcha, se cierra con la ventana.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated {
            guard let work = model?.unfinishedWork, !work.isEmpty else { return true }
            AppNotifier.shared.stillWorking(work)
            return false
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            // «Instalar y reiniciar» ya lo avisó en su ventana.
            guard !AppUpdater.shared.restarting, let work = model?.unfinishedWork, !work.isEmpty else {
                return .terminateNow
            }
            return QuitQuestion.confirm(work) ? .terminateNow : .terminateCancel
        }
    }

    @MainActor func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }
}

@main
struct AlfalfaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Preferences.Key.firstRunGuideSeen) private var firstRunGuideSeen = false
    @AppStorage(Preferences.Key.browserFirstRunSeen) private var browserFirstRunSeen = false
    /// Sólo actúa en la app empaquetada (AppUpdater.isPackaged); con `swift run` no hace nada.
    @ObservedObject private var updater = AppUpdater.shared

    init() {
        // Empaquetada (build-app.sh) la app tiene identificador propio; con `swift run` sus
        // preferencias vivían en el dominio «AlfalfaCode», el nombre del ejecutable.
        if let id = Bundle.main.bundleIdentifier, id != "AlfalfaCode" { Self.carryOverPreferences(old: "AlfalfaCode") }
        Self.carryOverPreferences()
    }

    /// La app se llamaba AlfalfaMac y sus preferencias (carpetas recientes, paneles
    /// plegados) viven en ese dominio: se copian una vez al de AlfalfaCode.
    static func carryOverPreferences(defaults: UserDefaults = .standard, old: String = "AlfalfaMac") {
        let marker = "preferencias.de.\(old).copiadas"
        guard !defaults.bool(forKey: marker) else { return }
        if let previous = defaults.persistentDomain(forName: old) {
            for (key, value) in previous where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: marker)
    }

    var body: some Scene {
        WindowGroup("AlfalfaCode") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 1100, minHeight: 640)
                .preferredColorScheme(.dark)
                .task {
                    delegate.model = model
                    AppNotifier.shared.windowOpened()
                    await model.reload()
                    offerFirstRunGuide()
                }
                .task { await updater.checkIfDue() }
                .environmentObject(updater)
                .sheet(isPresented: $updater.showWindow) {
                    UpdateWindow(work: model.unfinishedWork).environmentObject(updater)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Buscar actualización…") { model.checkForUpdate() }
            }
            // El mismo atajo que la barra lateral: lo que trae sin autorizar la carpeta en la que se trabaja.
            CommandGroup(after: .newItem) {
                Button("Revisar lo importado sin autorizar…") { model.reviewImports() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(model.importFolder == nil)
            }
            CommandGroup(after: .help) {
                Button("Primeros pasos") { showFirstRunGuide() }
            }
        }
        .defaultSize(width: 1280, height: 800)

        // AlfalfaCode ▸ Ajustes… (⌘,): el sistema pone el título en español gracias al Info.plist.
        Settings {
            SettingsView().environmentObject(model)
        }

        Window("Primeros pasos", id: FirstRunGuide.windowID) {
            FirstRunGuide().environmentObject(model)
                .preferredColorScheme(.dark)
        }
        .defaultPosition(.center)
        .windowResizability(.contentSize)
    }

    private func offerFirstRunGuide() {
        defer { model.firstRunGuideChecked = true }
        guard !firstRunGuideSeen, model.loadedSessionList, model.summaries.isEmpty, model.live.isEmpty,
              SettingsSection.requestedAtLaunch() == nil else { return }
        // La bienvenida de navegación no debe competir con la guía del primer arranque.
        browserFirstRunSeen = true
        showFirstRunGuide()
    }

    private func showFirstRunGuide() {
        firstRunGuideSeen = true
        openWindow(id: FirstRunGuide.windowID)
    }
}
