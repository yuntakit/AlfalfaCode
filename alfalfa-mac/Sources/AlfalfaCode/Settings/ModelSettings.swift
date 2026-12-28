import AlfalfaKit
import SwiftUI

/// Ajustes ▸ Modelo: con qué modelo, esfuerzo y modo de permisos empieza cada encargo nuevo.
struct ModelSettings: View {

    // MARK: - Propiedades

    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsTitle(text: "Modelo")
            SettingsBlock(title: "Modelo por defecto",
                          detail: "Cada encargo nuevo empieza con este modelo. Puedes cambiarlo en el encargo.") {
                Menu {
                    ModelMenuItems(app: model, groups: model.modelGroups, selected: model.defaultModel) { name in
                        model.choose(name) { model.defaultModel = $0 }
                    }
                } label: {
                    Text(model.hasNoModel ? model.modelLabel : model.label(for: model.defaultModel))
                }
                .fixedSize().accessibilityLabel("Modelo por defecto")
            }
            SettingsBlock(title: "Esfuerzo", detail: "Cuánto piensa el modelo antes de contestar.") {
                Picker("Esfuerzo", selection: binding(\.defaultEffort)) {
                    ForEach(Presentation.efforts, id: \.value) { Text($0.label).tag($0.value) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 420)
            }
            SettingsBlock(title: "Compactación",
                          detail: "Cuándo resume sola la conversación una sesión nueva. " + model.compaction.explanation) {
                CompactionDefaultPicker(point: binding(\.compaction))
            }
            SettingsBlock(title: "Permisos", detail: model.defaultMode.summary) {
                Picker("Permisos", selection: binding(\.defaultMode)) {
                    ForEach(PermissionMode.allCases.filter { $0 != .turbo }, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode)
                    }
                }
                .labelsHidden().fixedSize().accessibilityLabel("Modo de permisos por defecto")
            }
        }
    }

    // MARK: - Métodos privados

    private func binding<Value>(_ path: ReferenceWritableKeyPath<AppModel, Value>) -> Binding<Value> {
        Binding(get: { model[keyPath: path] }, set: { model[keyPath: path] = $0 })
    }
}

/// Ahorro, un porcentaje del menú u otro escrito, para las sesiones nuevas.
private struct CompactionDefaultPicker: View {

    // MARK: - Propiedades

    @Binding var point: CompactionPoint

    @State private var typing = false

    var body: some View {
        HStack(spacing: 10) {
            Picker("Compactación", selection: $point) {
                Text(CompactionPoint.saving.label).tag(CompactionPoint.saving)
                ForEach(CompactionPoint.options(including: point), id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().fixedSize().accessibilityLabel("Cuándo compactar en las sesiones nuevas")
            Button("Otro porcentaje…") { typing = true }
                .popover(isPresented: $typing, arrowEdge: .bottom) {
                    CompactionPercentField(percent: point.percentShown) { percent in
                        typing = false
                        point = .percent(percent)
                    }
                }
        }
    }
}
