/// Un trozo de un diff: su línea «@@ … @@» y lo que va debajo.
public struct DiffHunk: Equatable, Identifiable, Sendable {

    // MARK: - Tipos

    /// Líneas seguidas de la misma clase, que comparten fondo.
    public struct Run: Equatable, Identifiable, Sendable {
        public let id: Int
        public let kind: DiffLine.Kind
        public var lines: [DiffLine]
    }

    // MARK: - Propiedades

    /// La posición en el archivo.
    public let id: Int
    public let header: String?
    public var lines: [DiffLine] = []

    public var runs: [Run] {
        lines.reduce(into: []) { runs, line in
            if runs.last?.kind == line.kind {
                runs[runs.count - 1].lines.append(line)
            } else {
                runs.append(Run(id: runs.count, kind: line.kind, lines: [line]))
            }
        }
    }

    /// Sin las líneas en blanco del principio y del final: son contexto que no dice nada y sólo hacía hueco.
    public var trimmed: DiffHunk {
        let says = { (line: DiffLine) in line.kind != .context || line.text.contains { !$0.isWhitespace } }
        guard let first = lines.firstIndex(where: says), let last = lines.lastIndex(where: says) else {
            return DiffHunk(id: id, header: header)
        }
        return DiffHunk(id: id, header: header, lines: Array(lines[first...last]))
    }

    // MARK: - Métodos públicos

    /// Cada línea «@@» empieza uno. Lo que haya antes de la primera va suelto, sin perderse.
    public static func split(_ lines: some Sequence<DiffLine>) -> [DiffHunk] {
        lines.reduce(into: []) { hunks, line in
            if line.kind == .meta {
                hunks.append(DiffHunk(id: hunks.count, header: line.text))
            } else if hunks.isEmpty {
                hunks.append(DiffHunk(id: 0, header: nil, lines: [line]))
            } else {
                hunks[hunks.count - 1].lines.append(line)
            }
        }
    }
}
