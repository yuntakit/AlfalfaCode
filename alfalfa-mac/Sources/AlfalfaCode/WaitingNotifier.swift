import AlfalfaKit
import AppKit
import UserNotifications

/// Avisa con una notificación de macOS de que una sesión lleva dos minutos esperándote, también si trabaja en otro
/// proceso. La notificación sólo lleva el título de la sesión: ni la orden ni sus argumentos.
@MainActor
final class WaitingNotifier {
    private var notices = WaitingNotices()
    private var loop: Task<Void, Never>?

    /// `waiting` da, cada vez, las sesiones que esperan: su id, desde cuándo y su título.
    func start(_ waiting: @escaping @MainActor () -> [(id: String, since: Double?, title: String)]) {
        // Sin .app (swift run, pruebas) `UNUserNotificationCenter` cierra el proceso.
        guard loop == nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.check(waiting())
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    private func check(_ rows: [(id: String, since: Double?, title: String)]) {
        let now = Date().timeIntervalSince1970
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in notices.due(byID.mapValues(\.since), now: now) {
            guard let row = byID[id] else { continue }
            NSApp.requestUserAttention(.informationalRequest)
            send(id: id, title: row.title)
        }
    }

    private func send(id: String, title: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            // macOS pregunta la primera vez; si se negó, queda el estado «te espera» de la barra lateral.
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "AlfalfaCode te espera"
            content.body = title
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "espera-" + id, content: content, trigger: nil))
        }
    }
}
