import AlfalfaKit
import AppKit

/// Lo que sigue en marcha cuando no miras: qué se cortaría al salir, el aviso al terminar y volver desde él.
extension AppModel {

    // MARK: - Constantes

    /// La «sesión» de los avisos de Antigravity: al pulsarlos se abre su pantalla.
    static let antigravityNotice = "antigravity"

    // MARK: - Propiedades

    /// Lo que se cortaría si la app se cerrara ahora.
    var unfinishedWork: UnfinishedWork {
        UnfinishedWork(tasks: live.filter(\.isBusy).map(\.title),
                       processes: live.reduce(0) { $0 + $1.timeline.liveProcesses.count },
                       antigravity: antigravity.runningTask)
    }

    /// Avisar cuando un encargo termina o falla y la app no está delante.
    var notifyWhenDone: Bool {
        get { preferences.notifyWhenDone }
        set {
            objectWillChange.send()
            preferences.notifyWhenDone = newValue
        }
    }

    // MARK: - Métodos públicos

    /// Un turno terminó. Dentro de una cola no: avisa la cola entera.
    func notice(turnOf session: LiveSession, _ outcome: Outcome) {
        guard !session.workingQueue else { return }
        notice(FinishNotice(outcome: outcome, task: session.title), of: session)
    }

    func notice(queueOf session: LiveSession, _ queue: TaskQueue) {
        notice(FinishNotice(queue: queue, task: session.title), of: session)
    }

    func notice(antigravity outcome: Outcome) {
        guard notifyWhenDone else { return }
        FinishNotice(antigravity: outcome, task: antigravity.lastTask)
            .map { AppNotifier.shared.finished($0, session: Self.antigravityNotice) }
    }

    /// Al pulsar un aviso: su sesión, en la ventana, que puede estar cerrada. Vacío, sólo la ventana.
    func openFromNotice(_ id: String) {
        if id == Self.antigravityNotice {
            route = .antigravity
        } else if let session = live.first(where: { $0.id.uuidString == id || $0.sessionID == id }) {
            route = .live(session.id)
        } else if let summary = summaries.first(where: { $0.id == id }) {
            openPast(summary)
            if case let .live(open) = route, session(open)?.sessionID == id {} else { route = .past(id) }
        } else if !id.isEmpty, !loadedSessionList {
            // macOS abrió la app con el aviso: la lista aún no está leída.
            noticeToOpen = id
        }
        MainWindow.show()
    }

    // MARK: - Métodos privados

    private func notice(_ notice: FinishNotice?, of session: LiveSession) {
        guard let notice, notifyWhenDone else { return }
        AppNotifier.shared.finished(notice, session: session.sessionID ?? session.id.uuidString)
    }
}

/// La ventana principal, aunque se haya cerrado con agentes trabajando.
@MainActor
enum MainWindow {
    static var current: NSWindow? { NSApp.windows.first(where: isMain) }
    /// La app activa y con su ventana a la vista.
    static var isInFront: Bool { NSApp.isActive && NSApp.windows.contains { isMain($0) && !$0.isMiniaturized } }

    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = current {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            // Como un clic en el Dock: SwiftUI abre la que falta.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }

    /// Ni Ajustes ni «Primeros pasos», que son ventanas aparte.
    static func isMain(_ window: NSWindow) -> Bool {
        (window.isVisible || window.isMiniaturized) && window.title == "AlfalfaCode" && window.canBecomeMain
    }
}
