import AlfalfaKit
import AppKit
import UserNotifications

/// Los avisos de macOS: una sesión lleva dos minutos esperándote (también si trabaja en otro proceso), un encargo
/// acabó mientras mirabas otra cosa o la ventana se cerró con agentes trabajando. Sólo llevan el título de la sesión:
/// ni la orden ni sus argumentos. Al pulsar uno se abre su sesión.
@MainActor
final class AppNotifier: NSObject {

    // MARK: - Constantes

    static let shared = AppNotifier()
    nonisolated private static let sessionKey = "sesion"
    nonisolated private static let windowClosed = "sin-ventana"

    // MARK: - Propiedades privadas

    private var notices = WaitingNotices()
    private var loop: Task<Void, Never>?
    private var open: ((String) -> Void)?
    /// Ya se dijo que sigue trabajando sin ventana. Al cancelar «Salir» o cerrar Ajustes no se repite.
    private var saidStillWorking = false

    /// Sin .app (swift run, pruebas) `UNUserNotificationCenter` cierra el proceso.
    private var available: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    // MARK: - Métodos públicos

    /// `open` recibe la sesión del aviso que se pulsó. Al arrancar: macOS puede abrir la app con el aviso.
    func listen(open: @escaping (String) -> Void) {
        self.open = open
        if available { UNUserNotificationCenter.current().delegate = self }
    }

    /// `waiting` da, cada vez, las sesiones que esperan: su id, desde cuándo y su título.
    func start(_ waiting: @escaping @MainActor () -> [(id: String, since: Double?, title: String)]) {
        guard loop == nil, available else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.check(waiting())
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    /// Con la ventana delante no hace falta: lo dice la barra lateral.
    func finished(_ notice: FinishNotice, session id: String) {
        guard !MainWindow.isInFront else { return }
        send(key: "fin-" + id, title: notice.title, body: notice.body, session: id)
    }

    func windowOpened() { saidStillWorking = false }

    func stillWorking(_ work: UnfinishedWork) {
        guard !saidStillWorking, let notice = FinishNotice(windowClosedWith: work) else { return }
        saidStillWorking = true
        send(key: Self.windowClosed, title: notice.title,
             body: notice.body + " Pulsa para volver a abrir la ventana.")
    }

    // MARK: - Métodos privados

    private func check(_ rows: [(id: String, since: Double?, title: String)]) {
        let now = Date().timeIntervalSince1970
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in notices.due(byID.mapValues(\.since), now: now) {
            guard let row = byID[id] else { continue }
            NSApp.requestUserAttention(.informationalRequest)
            send(key: "espera-" + id, title: "AlfalfaCode te espera", body: row.title, session: id)
        }
    }

    private func send(key: String, title: String, body: String, session: String = "") {
        guard available else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            // macOS pregunta la primera vez; si se negó, queda el estado de la barra lateral.
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = [Self.sessionKey: session]
            try? await center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension AppNotifier: UNUserNotificationCenterDelegate {
    /// macOS calla los avisos de la app activa, y lo sigue siendo al cerrar su ventana.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        await MainActor.run { MainWindow.isInFront } ? [] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo[Self.sessionKey] as? String ?? ""
        await MainActor.run { open?(id) }
    }
}
