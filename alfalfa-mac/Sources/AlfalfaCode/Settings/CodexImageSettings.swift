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
    /// Los del Codex de la persona, o nil si no se pudieron leer: entonces el modelo se escribe.
    let models: CodexImageModels?
    let save: (Values) -> Void

    @State private var draft = Values()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let models {
                modelPicker(models)
                effortPicker(models.efforts(for: saved.model), standard: models.defaultEffort, selection: savedEffort)
            } else {
                LabeledContent("Modelo que prepara el pedido") {
                    TextField("Modelo de Codex que prepara el pedido", text: $draft.model,
                              prompt: Text("Predeterminado de Codex"))
                }
                effortPicker(Presentation.efforts.map(\.value) + ["ultra"], standard: nil, selection: $draft.effort)
            }
            Text("La imagen la dibuja siempre el modelo que decide OpenAI (gpt-image-2, en diciembre de 2026).")
                .font(.caption).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if models == nil {
                Button("Guardar ajustes de imágenes") { save(draft) }
                    .disabled(draft.arguments == saved.arguments)
            }
        }
        .onChange(of: saved, initial: true) { draft = saved }
    }

    // MARK: - Propiedades privadas

    private var savedEffort: Binding<String> {
        Binding(get: { saved.effort }, set: { save(Values(model: saved.model, effort: $0)) })
    }

    // MARK: - Métodos privados

    private func modelPicker(_ models: CodexImageModels) -> some View {
        Picker("Modelo que prepara el pedido", selection: Binding(get: { saved.model }, set: { model in
            save(Values(model: model, effort: models.effort(saved.effort, movingTo: model)))
        })) {
            Text(Self.standard(models.defaultModel.map(models.name(of:)))).tag("")
            Divider()
            ForEach(models.options(chosen: saved.model)) { Text($0.name).tag($0.id) }
        }
    }

    /// Uno guardado que el modelo no admite sigue a la vista, para que se pueda cambiar.
    private func effortPicker(_ efforts: [String], standard: String?, selection: Binding<String>) -> some View {
        let current = selection.wrappedValue
        return Picker("Esfuerzo de razonamiento", selection: selection) {
            Text(Self.standard(standard.map(Self.label))).tag("")
            Divider()
            ForEach(current.isEmpty || efforts.contains(current) ? efforts : efforts + [current], id: \.self) {
                Text(Self.label($0)).tag($0)
            }
        }
    }

    private static func standard(_ value: String?) -> String {
        "Predeterminado de Codex" + (value.map { " (\($0))" } ?? "")
    }

    private static func label(_ effort: String) -> String {
        ["none": "Ninguno", "minimal": "Mínimo", "ultra": "Ultra"][effort] ?? Presentation.effortLabel(effort)
    }
}
