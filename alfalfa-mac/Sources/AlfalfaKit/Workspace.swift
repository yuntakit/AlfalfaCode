import Foundation

public struct DiffLine: Equatable, Identifiable, Sendable {
    public enum Kind: Sendable { case context, added, removed, meta }
    public var id: Int
    public var kind: Kind
    public var text: String
}

public struct DiffFile: Equatable, Identifiable, Sendable {
    public var path: String
    public var added = 0
    public var removed = 0
    public var lines: [DiffLine] = []
    /// No está en el último commit: lo creó el agente o la persona.
    public var isNew = false
    public var id: String { path }
}

extension DiffFile {
    static let openFiles = 8
    static let openLines = 40

    /// Un cambio pequeño se enseña abierto. De uno mayor, la lista de archivos, y se abre el que interese: entero
    /// taparía lo demás del panel.
    public static func startOpen(_ files: [DiffFile]) -> Bool {
        files.count <= openFiles && files.reduce(0) { $0 + $1.lines.count } <= openLines
    }
}

public enum DiffParser {
    private static let renamed = "rename to "

    /// Interpreta la salida de `git diff`. Conserva como máximo `maxLines` líneas visibles por archivo.
    public static func parse(_ text: String, maxLines: Int = 400) -> [DiffFile] {
        var files: [DiffFile] = []
        var inHunk = false
        for raw in lines(of: text) {
            let line = String(raw)
            if line.hasPrefix("diff --git ") {
                files.append(DiffFile(path: path(inHeader: line)))
                inHunk = false
            } else if files.isEmpty {
                continue
            } else if line.hasPrefix("@@") {
                inHunk = true
                append(&files, .meta, line, maxLines)
            } else if !inHunk {
                if line.hasPrefix("new file mode ") { files[files.count - 1].isNew = true }
                if line.hasPrefix(renamed) { files[files.count - 1].path = unquoted(String(line.dropFirst(renamed.count))) }
            } else if line.hasPrefix("+") {
                files[files.count - 1].added += 1
                append(&files, .added, line, maxLines)
            } else if line.hasPrefix("-") {
                files[files.count - 1].removed += 1
                append(&files, .removed, line, maxLines)
            } else if !line.isEmpty {
                append(&files, .context, line, maxLines)
            }
        }
        return files
    }

    /// Un archivo entero como lo daría `git diff` si acabara de crearse.
    static func created(_ path: String, text: String, maxLines: Int = 400) -> DiffFile {
        var rows = lines(of: text)
        if rows.last?.isEmpty == true { rows.removeLast() }
        var files = [DiffFile(path: path, added: rows.count, isNew: true)]
        if !rows.isEmpty { append(&files, .meta, "@@ -0,0 +1,\(rows.count) @@", maxLines) }
        for row in rows.prefix(maxLines) { append(&files, .added, "+" + row, maxLines) }
        return files[0]
    }

    /// La lista completa de `git diff --numstat` con las líneas del diff (recortado) que haya de
    /// cada archivo: así los totales y el número de archivos son los de verdad aunque el diff no
    /// se haya leído entero. Sin filas válidas, `detailed` tal cual.
    public static func merge(numstat: String, detailed: [DiffFile]) -> [DiffFile] {
        let byPath = Dictionary(detailed.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var files: [DiffFile] = []
        for row in numstat.split(separator: "\n") {
            let parts = row.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let path = unquoted(String(parts[2]))
            var file = byPath[path] ?? DiffFile(path: path)
            file.added = Int(parts[0]) ?? 0  // «-» en los binarios
            file.removed = Int(parts[1]) ?? 0
            files.append(file)
        }
        return files.isEmpty ? detailed : files
    }

    /// Git pone entre comillas, con barras como en C, los nombres que llevan comillas o saltos de línea.
    static func unquoted(_ name: String) -> String {
        guard name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") else { return name }
        let escapes: [UInt8: UInt8] = [UInt8(ascii: "n"): 10, UInt8(ascii: "t"): 9, UInt8(ascii: "r"): 13,
                                       UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "f"): 12,
                                       UInt8(ascii: "v"): 11]
        var rest = Array(name.utf8.dropFirst().dropLast())[...]
        var bytes: [UInt8] = []
        while let byte = rest.popFirst() {
            guard byte == UInt8(ascii: "\\"), let next = rest.popFirst() else {
                bytes.append(byte)
                continue
            }
            if let value = UInt8(String(decoding: [next] + rest.prefix(2), as: UTF8.self), radix: 8), rest.count >= 2 {
                bytes.append(value)
                rest = rest.dropFirst(2)
            } else {
                bytes.append(escapes[next] ?? next)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Privado

    /// «\r\n» es un solo carácter para Swift: sin quitarlo, un archivo de Windows salía entero en una línea.
    private static func lines(of text: String) -> [Substring] {
        text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// El archivo de «diff --git a/x b/x», que puede llevar espacios. En un cambio de nombre manda «rename to».
    private static func path(inHeader line: String) -> String {
        let names = line.dropFirst("diff --git ".count)
        if names.hasSuffix("\""), let second = names.range(of: " \"b/", options: .backwards) {
            return String(unquoted(String(names[second.lowerBound...].dropFirst())).dropFirst(2))
        }
        let half = names.suffix(max(0, names.count - 1) / 2)
        if half.hasPrefix("b/"), names.hasPrefix("a/" + half.dropFirst(2) + " ") { return String(half.dropFirst(2)) }
        if let second = names.range(of: " b/", options: .backwards) { return String(names[second.upperBound...]) }
        return String(names)
    }

    private static func append(_ files: inout [DiffFile], _ kind: DiffLine.Kind, _ text: String, _ maxLines: Int) {
        let index = files.count - 1
        guard files[index].lines.count < maxLines else { return }
        files[index].lines.append(DiffLine(id: files[index].lines.count, kind: kind, text: text))
    }
}

public struct GitSnapshot: Equatable, Sendable {
    public var branch: String?
    public var files: [DiffFile]
    public var added: Int { files.reduce(0) { $0 + $1.added } }
    public var removed: Int { files.reduce(0) { $0 + $1.removed } }
    /// false si en este Mac no hay un git que se pueda usar sin instalar nada (ver `Workspace.git`).
    public var gitAvailable = true
}

public enum Workspace {
    /// Lo que se lee de `git diff` para el panel. Un repositorio con miles de archivos cambiados
    /// daba más de 100 MB: leerlo y convertirlo a texto en cada refresco dejaba la app al 30 % de CPU.
    public static let diffLimit = 1_000_000

    /// Ejecuta una orden de solo lectura y devuelve stdout, o nil si falla.
    static func capture(_ executable: String, _ arguments: [String], in directory: URL) async -> String? {
        await capture(executable, arguments, in: directory, limit: nil)?.text
    }

    /// Como `capture`, pero deja de leer y termina la orden al pasar de `limit` bytes; entonces
    /// el texto llega hasta el último salto de línea leído y `truncated` es true.
    static func capture(_ executable: String, _ arguments: [String], in directory: URL,
                        limit: Int?) async -> (text: String, truncated: Bool)? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.currentDirectoryURL = directory
                var env = ProcessInfo.processInfo.environment
                env["GIT_OPTIONAL_LOCKS"] = "0"
                env["GIT_CONFIG_COUNT"] = "1"
                env["GIT_CONFIG_KEY_0"] = "core.fsmonitor"
                env["GIT_CONFIG_VALUE_0"] = "false"
                process.environment = env
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch { continuation.resume(returning: nil); return }
                let handle = pipe.fileHandleForReading
                var data = Data()
                var truncated = false
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    data.append(chunk)
                    if let limit, data.count > limit {
                        truncated = true
                        process.terminate()
                        break
                    }
                }
                try? handle.close()
                process.waitUntilExit()
                if truncated {
                    // Hasta la última línea completa: nunca media línea ni medio carácter.
                    if let end = data.lastIndex(of: UInt8(ascii: "\n")) { data = data[..<end] }
                    continuation.resume(returning: (String(decoding: data, as: UTF8.self), true))
                } else {
                    continuation.resume(returning: process.terminationStatus == 0
                                        ? (String(decoding: data, as: UTF8.self), false) : nil)
                }
            }
        }
    }

    /// Si están las herramientas de línea de órdenes de Apple (o Xcode). Sin ellas, `/usr/bin/git`
    /// es sólo un atajo que abre el diálogo de macOS para instalarlas. `xcode-select -p` no lo abre.
    public static let appleToolsInstalled: Bool = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }()

    /// El git que se puede usar sin que macOS pida instalar nada: `/usr/bin/git` si están las
    /// herramientas de Apple; si no, otro del PATH (Homebrew, por ejemplo); si no hay, nil.
    public static func git(environment: [String: String] = ProcessInfo.processInfo.environment,
                           appleTools: Bool = appleToolsInstalled,
                           isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        if appleTools { return "/usr/bin/git" }
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for directory in path + ["/opt/homebrew/bin", "/usr/local/bin"] where !directory.isEmpty && directory != "/usr/bin" {
            let candidate = (directory as NSString).appendingPathComponent("git")
            if isExecutable(candidate) { return candidate }
        }
        return nil
    }

    /// Todo lo que aún no está en un commit: lo cambiado, lo preparado con `git add` y los archivos nuevos.
    public static func snapshot(of directory: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async -> GitSnapshot {
        guard let git = git(environment: environment) else {
            var empty = GitSnapshot(branch: nil, files: [])
            empty.gitAvailable = false
            return empty
        }
        guard let place = await place(of: directory, git: git) else { return GitSnapshot(branch: nil, files: []) }
        async let new = newFiles(git: git, in: place.root, environment: environment)
        let options = ["--no-ext-diff", "--no-textconv", "--no-color"]
        let diff = await capture(git, ["-c", "core.quotePath=false", "diff", "--src-prefix=a/", "--dst-prefix=b/"]
                                 + options + [place.base], in: place.root, limit: diffLimit)
        // La redacción va antes de interpretar el diff: ninguna línea expuesta contiene la clave.
        let clean = Redactor.clean(diff?.text ?? "", environment: environment)
        var files = DiffParser.parse(clean)
        if diff?.truncated == true,
           let numstat = await capture(git, ["-c", "core.quotePath=false", "diff", "--numstat", "--no-renames"]
                                       + options + [place.base], in: place.root) {
            files = DiffParser.merge(numstat: Redactor.clean(numstat, environment: environment), detailed: files)
        }
        files = (files + (await new)).sorted { $0.path < $1.path }
        for index in files.indices where PrivateFile.matches(files[index].path) {
            files[index].lines = [DiffLine(id: 0, kind: .meta, text: "No se enseña: puede llevar claves.")]
        }
        return GitSnapshot(branch: place.branch, files: files)
    }

    /// La raíz del repositorio, su rama y con qué se compara; nil fuera de un repositorio.
    private static func place(of directory: URL, git: String) async -> (root: URL, branch: String, base: String)? {
        func ask(_ arguments: String...) async -> [String] {
            (await capture(git, arguments, in: directory) ?? "").split(separator: "\n").map(String.init)
        }
        let known = await ask("rev-parse", "--show-toplevel", "--abbrev-ref", "HEAD")
        if known.count == 2 { return (URL(fileURLWithPath: known[0]), known[1], "HEAD") }
        // Sin ningún commit todavía no hay HEAD: se compara con una carpeta vacía.
        guard let root = await ask("rev-parse", "--show-toplevel").first,
              let branch = await ask("symbolic-ref", "--short", "HEAD").first,
              let empty = await ask("hash-object", "-t", "tree", "/dev/null").first else { return nil }
        return (URL(fileURLWithPath: root), branch, empty)
    }

    public static func ollamaURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        URL(string: environment["ALFALFA_OLLAMA_URL"] ?? "http://127.0.0.1:11434") ?? URL(string: "http://127.0.0.1:11434")!
    }

    /// Comprueba si Ollama responde. No envía credenciales.
    public static func ollamaReachable(at base: URL = ollamaURL()) async -> Bool {
        var request = URLRequest(url: base.appendingPathComponent("api/tags"), timeoutInterval: 3)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }
}
