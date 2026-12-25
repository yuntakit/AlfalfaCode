import AlfalfaKit
import SwiftUI

/// Un turno que falló: el motivo, en rojo, y cómo seguir mientras nadie lo haya hecho. Delante va lo que lo arregla:
/// abrir Ollama, iniciar sesión, cambiar la clave o usar otro modelo. Reintentar sin más, sólo si puede servir.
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
                WrappingRow(spacing: 8, lineSpacing: 8) {
                    if let fix { fixButton(fix) }
                    if isDefinitive {
                        otherModel(primary: fix == nil)
                        retry(primary: false)
                    } else {
                        retry(primary: true)
                        otherModel(primary: false)
                    }
                }
                if let error = app.providersError, fix != nil {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.danger.opacity(0.45)))
        .accessibilityElement(children: .contain)
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var app: AppModel
    @Environment(\.openSettings) private var openSettings

    /// Lo que lo arregla y se puede hacer desde aquí: un Ollama de otro equipo no se puede abrir.
    private var fix: FailureReason.Fix? {
        switch FailureReason.fix(for: text) {
        case .openOllama where !app.canOpenOllama: nil
        case .signInToOllama where !app.canOpenOllama: .openProviders
        case let fix: fix
        }
    }

    private var isDefinitive: Bool { fix != nil || FailureReason.isDefinitive(text) }

    // MARK: - Métodos privados

    @ViewBuilder private func fixButton(_ fix: FailureReason.Fix) -> some View {
        switch fix {
        case .openOllama:
            choice(app.openingOllama ? "Abriendo Ollama…" : "Abrir Ollama y reintentar", primary: true) {
                Task { if await app.openOllama() { session.retry() } }
            }
            .disabled(app.openingOllama)
        case .signInToOllama:
            choice("Abrir Ollama…", primary: true) { Task { await app.openOllama(toSignIn: true) } }
                .help("Inicia sesión en Ollama y vuelve aquí a reintentar")
        case .signInToClaudeCode:
            choice("Iniciar sesión en Claude Code…", primary: true) { Task { await app.signInToClaudeCode() } }
                .help("Se abre Terminal. Al terminar, vuelve aquí a reintentar")
        case .openProviders:
            choice("Abrir Proveedores…", primary: true, action: openProviders)
                .help("Cambia la clave o la cuenta del modelo y vuelve aquí a reintentar")
        }
    }

    private func retry(primary: Bool) -> some View {
        choice("Reintentar", primary: primary) { session.retry() }
            .help("El agente sigue con tu último mensaje, sin que lo escribas otra vez")
    }

    /// Los mismos modelos que el menú de la sesión. Al elegir uno, sigue con él lo que se quedó a medias.
    private func otherModel(primary: Bool) -> some View {
        Menu {
            ModelMenuItems(app: app, groups: app.modelGroups, selected: session.model) { name in
                app.choose(name) {
                    session.change(model: $0)
                    session.retry()
                }
            }
            Divider()
            Button("Proveedores…", action: openProviders)
        } label: {
            label("Usar otro modelo", primary: primary, isMenu: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Sigue con tu último mensaje en otro modelo").accessibilityLabel("Usar otro modelo")
    }

    private func openProviders() {
        UserDefaults.standard.set(SettingsSection.proveedores.rawValue, forKey: Preferences.Key.section)
        openSettings()
    }

    private func choice(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, primary: primary) }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private func label(_ title: String, primary: Bool, isMenu: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13, weight: .medium))
            if isMenu { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
        }
        .foregroundStyle(primary ? Theme.dark : Theme.text)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(primary ? Theme.light : Theme.control, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}
