import AlfalfaKit
import SwiftUI

/// Ajustes ▸ Proveedores ▸ Generación de imágenes: con qué modelo dibuja la API de OpenAI.
struct OpenAIImageModelPicker: View {

    // MARK: - Constantes

    /// La opción «Otro…»: no choca con ningún identificador, que nunca va vacío.
    private static let other = ""

    // MARK: - Propiedades

    let models: OpenAIImageModels
    /// Recibe lo que se le pasa a `--modelo-imagen-openai`.
    let save: (String) -> Void

    @State private var typing = false
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Modelo de imagen", selection: selection) {
                ForEach(models.options, id: \.self) { name in
                    Text(name == models.standard ? name + " (predeterminado)" : name).tag(name)
                }
                Divider()
                Text("Otro…").tag(Self.other)
            }
            if typing {
                HStack {
                    TextField("Identificador del modelo de OpenAI", text: $typed, prompt: Text("gpt-image-…"))
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(saveTyped)
                        .onAppear { focused = true }
                    Button("Guardar", action: saveTyped).disabled(!OpenAIImageModels.isValid(clean))
                }
            }
            Text(typing || !models.known.contains(models.current)
                 ? "De un modelo que no está en la lista puede faltar el coste estimado antes de cada imagen."
                 : "Flare es más rápido y Sunburst cuida más el detalle. El coste estimado sale antes de cada imagen.")
                .font(.caption).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: models) { typing = false }
    }

    // MARK: - Propiedades privadas

    private var clean: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var selection: Binding<String> {
        Binding(get: { typing ? Self.other : models.current }, set: { name in
            typing = name == Self.other
            if !typing { choose(name) }
        })
    }

    // MARK: - Métodos privados

    private func choose(_ name: String) {
        if name != models.current { save(models.argument(for: name)) }
    }

    private func saveTyped() {
        guard OpenAIImageModels.isValid(clean) else { return }
        if clean == models.current { typing = false } else { choose(clean) }
    }
}
