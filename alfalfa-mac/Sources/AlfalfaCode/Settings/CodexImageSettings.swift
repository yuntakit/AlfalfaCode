import AlfalfaKit
import SwiftUI

/// Ajustes ▸ Proveedores ▸ Generación de imágenes, con «ChatGPT mediante Codex»: el modelo y el esfuerzo con los que
/// Codex prepara el pedido. El modelo que dibuja lo decide OpenAI.
struct CodexImageSettings: View {

    // MARK: - Tipos

    /// Vacío: el predeterminado de Codex.
    struct Values: Equatable {
        var model = ""
        var effort = ""

        /// Lo que se le pasa a `--ajustes-imagen-codex`.
        var arguments: [String] {
            let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
            return [name.isEmpty ? "-" : name, effort.isEmpty ? "-" : effort]
        }
    }

    // MARK: - Propiedades

    let saved: Values
    let save: (Values) -> Void

    @State private var draft = Values()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Modelo que prepara el pedido") {
                TextField("Modelo de Codex que prepara el pedido", text: $draft.model,
                          prompt: Text("Predeterminado de Codex"))
            }
            Picker("Esfuerzo de razonamiento", selection: $draft.effort) {
                Text("Predeterminado de Codex").tag("")
                Text("Ninguno").tag("none")
                Text("Mínimo").tag("minimal")
                ForEach(Presentation.efforts, id: \.value) { effort in
                    Text(effort.label).tag(effort.value)
                }
                Text("Ultra").tag("ultra")
            }
            Text("Este modelo de Codex sólo prepara el pedido de cada imagen; no la dibuja. El que la dibuja lo decide "
                 + "OpenAI (gpt-image-2, en diciembre de 2026) y no se puede elegir. Usa un modelo y un esfuerzo "
                 + "admitidos por Codex.")
                .font(.caption).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Guardar ajustes de imágenes") { save(draft) }
                .disabled(draft.arguments == saved.arguments)
        }
        .onChange(of: saved, initial: true) { draft = saved }
    }
}
