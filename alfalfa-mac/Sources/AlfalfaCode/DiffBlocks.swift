import AlfalfaKit
import SwiftUI

/// Las líneas de un diff, cada trozo en su recuadro y con el fondo de las añadidas y las quitadas a todo lo ancho.
///
/// El texto de un trozo es uno solo, para poder seleccionarlo entero. Los fondos van detrás, en una copia invisible
/// partida por clases: con la misma letra y el mismo ancho, cada línea cae en su sitio.
struct DiffBlocks: View {

    // MARK: - Propiedades

    let lines: [DiffLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(DiffHunk.split(lines).map(\.trimmed)) { hunk in
                if let header = hunk.header {
                    Text(header).foregroundStyle(Theme.secondary).textSelection(.enabled)
                }
                if !hunk.lines.isEmpty { block(hunk) }
            }
        }
        .font(.system(.subheadline, design: .monospaced))
    }

    // MARK: - Métodos privados

    private func block(_ hunk: DiffHunk) -> some View {
        let runs = hunk.runs
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(runs) { run in
                    // Con su altura fija: si no, la pila la reparte entre los trozos y puede quitarle una línea a uno.
                    Text(run.lines.map(shown).joined(separator: "\n")).fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .padding(.horizontal, 10)
                        // El aire de arriba y el de abajo son del color de la primera y de la última.
                        .padding(.top, run.id == 0 ? 7 : 0).padding(.bottom, run.id == runs.count - 1 ? 7 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(background(run.kind))
                }
            }
            .accessibilityHidden(true)
            Text(styled(hunk.lines)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 7)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func styled(_ lines: [DiffLine]) -> AttributedString {
        var text = AttributedString()
        for (index, line) in lines.enumerated() {
            var part = AttributedString(shown(line) + (index + 1 < lines.count ? "\n" : ""))
            part.foregroundColor = color(line.kind)
            text.append(part)
        }
        return text
    }

    /// Una línea vacía también ocupa la suya, y una muy larga se corta.
    private func shown(_ line: DiffLine) -> String {
        line.text.isEmpty ? " " : String(line.text.prefix(FileDiff.lineLength))
    }

    private func color(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.alfalfaLight
        case .removed: return Theme.danger
        case .meta: return Theme.secondary
        case .context: return Theme.text
        }
    }

    private func background(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.added
        case .removed: return Theme.removed
        default: return .clear
        }
    }
}
