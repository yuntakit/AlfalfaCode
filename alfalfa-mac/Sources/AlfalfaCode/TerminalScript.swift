import AppKit

/// Abre un guion en Terminal. El guion se borra él mismo al empezar; si Terminal no llegó a abrirlo, se borra aquí.
@MainActor
enum TerminalScript {

    enum Failure: Error { case notWritten, notOpened }

    static func open(_ content: String, named name: String) async throws {
        let files = FileManager.default
        let script = files.temporaryDirectory.appendingPathComponent("\(name) \(UUID().uuidString).command")
        do {
            try Data(content.utf8).write(to: script, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            try? files.removeItem(at: script)
            throw Failure.notWritten
        }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        do {
            _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: .init())
        } catch {
            try? files.removeItem(at: script)
            throw Failure.notOpened
        }
    }
}
