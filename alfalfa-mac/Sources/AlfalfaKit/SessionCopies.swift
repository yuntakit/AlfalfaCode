import CryptoKit
import Foundation

/// Las versiones de los archivos que escribió el agente. El motor guarda cada una en la carpeta privada de la sesión
/// (`before-<huella>`), la de antes y la de después de cada edición: con ellas se ve qué cambió un paso aunque el archivo
/// haya cambiado cien veces desde entonces.
public struct SessionCopies: Sendable {

    // MARK: - Constantes

    /// El mayor archivo que escribe el motor (`MAX_FILE`).
    private static let limit = 1_048_576

    // MARK: - Propiedades

    private let files: SessionActivityFiles?
    private let project: URL?

    // MARK: - Inicializadores

    /// `home`: la carpeta de AlfalfaCode (`~/.alfalfa`). `project`: la de la sesión, por si la última versión sigue ahí.
    public init(sessionID: String, project: String?, home: URL = SessionsWatcher.directory().deletingLastPathComponent()) {
        files = SessionActivityFiles(home: home, sessionID: sessionID)
        self.project = project.map { URL(fileURLWithPath: $0) }
    }

    // MARK: - Métodos públicos

    /// El texto de esa versión; vacío si el archivo no existía. nil si no se guardó (un motor anterior sólo guardaba la
    /// de antes) o no es texto.
    func text(_ version: String, of path: String) -> String? {
        if version == FileEdit.new || version == FileEdit.deleted { return "" }
        guard version.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil else { return nil }
        let kept = try? files?.read(["before-" + version], limit: Self.limit, privateFile: true)
        return (kept ?? inProject(version, path)).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: - Métodos privados

    /// El del disco, si sigue siendo esa versión.
    private func inProject(_ version: String, _ path: String) -> Data? {
        guard let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : project?.appendingPathComponent(path),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) <= Self.limit,
              let data = try? Data(contentsOf: url) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == version ? data : nil
    }
}
