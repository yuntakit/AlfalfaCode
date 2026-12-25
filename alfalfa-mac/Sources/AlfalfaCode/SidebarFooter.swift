import AlfalfaKit
import SwiftUI

/// El pie de la barra lateral, como el de Claude: el nombre de Ajustes y el proveedor del modelo
/// elegido abren un menú con Ajustes, sus partes y las actualizaciones; la rueda abre Ajustes.
struct SidebarFooter: View {

    // MARK: - Propiedades

    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL
    @AppStorage(Preferences.Key.displayName) private var savedName = ""
    @State private var reporting = false

    var body: some View {
        HStack(spacing: 10) {
            accountMenu
            if busy { ProgressView().controlSize(.small).help("Buscando actualización de AlfalfaCode") }
            Button { open(.general) } label: {
                Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(Theme.text)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Ajustes (⌘,)")
            .accessibilityLabel("Ajustes")
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 14)
        .overlay(alignment: .top) { Divider().overlay(Theme.border) }
        .sheet(isPresented: $reporting) { ReportView().environmentObject(model) }
    }

    // MARK: - Propiedades privadas

    private var name: String { Preferences.shownName(saved: savedName, system: NSFullUserName()) }

    private var busy: Bool { model.update == .checking || model.update == .updating }

    private var accountMenu: some View {
        Menu {
            Text(model.hasNoModel ? model.currentProviderName : "\(model.modelLabel) · \(model.currentProviderName)")
            Button { open(.general) } label: { Label("Ajustes", systemImage: "gearshape") }
                .keyboardShortcut(",", modifiers: .command)
            Button { open(.proveedores) } label: { Label("Proveedores", systemImage: "server.rack") }
            Button { open(.modelo) } label: { Label("Modelo por defecto", systemImage: "cpu") }
            Divider()
            Button { model.checkForUpdate() } label: {
                Label(busy ? "Buscando actualización…" : "Buscar actualización", systemImage: "arrow.down.circle")
            }
            .disabled(busy)
            Button { Task { await model.reload() } } label: {
                Label("Actualizar sesiones y modelos", systemImage: "arrow.clockwise")
            }
            Divider()
            Button { reporting = true } label: { Label("Reportar un error…", systemImage: "exclamationmark.bubble") }
            Button { openURL(Links.privacy) } label: { Label("Privacidad", systemImage: "hand.raised") }
        } label: {
            label
        }
        // Con el estilo de botón, el menú dibuja la etiqueta entera: el círculo, el nombre y la flecha.
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Ajustes y actualizaciones")
        .accessibilityLabel("\(name), \(model.currentProviderName). Abre Ajustes y actualizaciones")
    }

    private var label: some View {
        HStack(spacing: 11) {
            Text(Preferences.initial(of: name)).font(.headline)
                .frame(width: 32, height: 32)
                .background(Theme.alfalfa, in: Circle()).foregroundStyle(Theme.dark)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                Text(model.currentProviderName).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Métodos privados

    /// Abre la ventana de Ajustes en una de sus partes.
    private func open(_ section: SettingsSection) {
        UserDefaults.standard.set(section.rawValue, forKey: Preferences.Key.section)
        openSettings()
    }
}
