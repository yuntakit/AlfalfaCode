import Foundation

/// Los archivos que git todavía no sigue. `git diff` no los nombra, y lo que un agente crea suele ser justo eso.
extension Workspace {

    // MARK: - Constantes

    /// Hasta dónde se leen sus nombres.
    static let newNamesLimit = 200_000
    /// Un archivo más grande sale sin sus líneas.
    static let newFileLimit = 200_000
    /// Está sólo en iCloud (`SF_DATALESS`): leerlo lo descargaría.
    private static let onlyInCloud: UInt32 = 0x4000_0000
    /// Las llenan las herramientas, no el agente. Sin un `.gitignore` traen miles de archivos y taparían los suyos.
    private static let generated = ["node_modules", ".venv", "venv", "__pycache__", ".pytest_cache", ".build",
                                    "DerivedData", "Pods", ".gradle", ".next", ".dart_tool", ".DS_Store"]

    // MARK: - Métodos

    static func newFiles(git: String, in root: URL, environment: [String: String]) async -> [DiffFile] {
        let listed = await capture(git, ["-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard"]
                                   + generated.map { "--exclude=" + $0 }, in: root, limit: newNamesLimit)
        var budget = diffLimit
        // Los que acaban en «/» son otros repositorios (un worktree dentro del proyecto), no archivos.
        return (listed?.text ?? "").split(separator: "\n").filter { !$0.hasSuffix("/") }.map { row in
            let path = DiffParser.unquoted(String(row))
            guard budget > 0, !PrivateFile.matches(path),
                  let text = text(of: root.appendingPathComponent(path), limit: min(newFileLimit, budget)) else {
                return DiffFile(path: path, isNew: true)
            }
            budget -= text.utf8.count
            return DiffParser.created(path, text: Redactor.clean(text, environment: environment))
        }
    }

    // MARK: - Métodos privados

    /// El texto de un archivo normal, o nil si es binario, pasa de `limit` bytes o no está en este Mac.
    private static func text(of url: URL, limit: Int) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
              info.st_flags & onlyInCloud == 0, let data = try? Data(contentsOf: url), data.count <= limit,
              !data.prefix(8000).contains(0) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Archivos que suelen llevar claves: en «Cambios» sale su nombre, no lo que tienen dentro.
enum PrivateFile {
    static let notice = "No se enseña: puede llevar claves."
    private static let names: Set<String> = [".env", ".npmrc", ".netrc", ".pypirc", "credentials.json"]
    private static let extensions: Set<String> = ["pem", "key", "p8", "p12", "pfx", "jks", "keystore"]
    private static let samples: Set<String> = ["example", "sample", "template", "dist", "ejemplo"]

    static func matches(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let suffix = (name as NSString).pathExtension
        if name.hasPrefix(".env.") { return !samples.contains(suffix) }
        return names.contains(name) || extensions.contains(suffix)
            || (name.hasPrefix("id_") && ["id_rsa", "id_ed25519", "id_ecdsa", "id_dsa"].contains(name))
    }
}
