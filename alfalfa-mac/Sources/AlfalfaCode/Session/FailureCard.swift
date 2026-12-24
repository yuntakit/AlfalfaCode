import AlfalfaKit
import SwiftUI

/// Un turno que falló: el motivo, en rojo, y «Reintentar» mientras nadie haya seguido. Si es cosa de la clave o de la
/// cuenta, delante va el camino a Proveedores: reintentar sin cambiarla fallaría igual.
struct FailureCard: View {

    // MARK: - Propiedades

    /// El motivo; vacío si ya se lee justo encima.
    let text: String
    let canRetry: Bool
    let session: LiveSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.octagon").font(.system(size: 13)).foregroundStyle(Theme.danger)
                VStack(alignment: .leading, spacing: 4) {
                    Text("El encargo falló").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.danger)
                    if !text.isEmpty {
                        Text(TextPreview(text, maxLines: 20).shown).font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if canRetry {
                HStack(spacing: 8) {
                    if FailureReason.isAboutAccess(text) {
                        choice("Abrir Proveedores…", primary: true, action: openProviders)
                            .help("Cambia la clave o la cuenta del modelo y vuelve aquí a reintentar")
                    }
                    choice("Reintentar", primary: !FailureReason.isAboutAccess(text)) { session.retry() }
                        .help("El agente sigue con tu último mensaje, sin que lo escribas otra vez")
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.danger.opacity(0.45)))
        .accessibilityElement(children: .contain)
    }

    // MARK: - Propiedades privadas

    @Environment(\.openSettings) private var openSettings

    // MARK: - Métodos privados

    private func openProviders() {
        UserDefaults.standard.set(SettingsSection.proveedores.rawValue, forKey: Preferences.Key.section)
        openSettings()
    }

    private func choice(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(primary ? Theme.dark : Theme.text)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(primary ? Theme.light : Theme.control, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }
}
