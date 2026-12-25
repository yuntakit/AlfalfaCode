import AlfalfaKit
import SwiftUI

/// «¿Quién lo hace?»: sale en Nuevo encargo mientras no hay un modelo que se pueda usar.
struct FirstRunCard: View {
    let openProviders: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("¿Quién lo hace?").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Elige uno para empezar; en cada encargo puedes usar otro.")
                    .font(.callout).foregroundStyle(Theme.secondary)
            }
            StartOptions(openProviders: openProviders)
        }
        .padding(16)
        .frame(maxWidth: 500, alignment: .leading)
        .multilineTextAlignment(.leading)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Con qué modelo empezar")
    }
}

/// Lo mismo al mandar un encargo sin modelo: lo escrito se queda y sale en cuanto se elige.
struct StartSheet: View {

    // MARK: - Propiedades

    let openProviders: () -> Void
    /// Ya hay modelo; se llama antes de cerrar la hoja.
    let onReady: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("¿Quién hace este encargo?").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Sale en cuanto elijas; en el siguiente puedes usar otro.").foregroundStyle(Theme.secondary)
            }
            StartOptions(openProviders: openProviders)
            HStack {
                Spacer()
                Button("Ahora no", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
        .onChange(of: model.mustChooseModel, initial: true) { _, missing in
            guard !missing else { return }
            onReady()
            dismiss()
        }
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
}

/// Con qué se puede trabajar, cada cosa con el botón que la deja lista: primero lo que ya está y, después, lo que
/// pide un paso. Lo gratis va al final, con su aviso de datos.
struct StartOptions: View {

    // MARK: - Propiedades

    let openProviders: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider().overlay(Theme.border) }
                    StartRow(row: row, isMain: row.id == rows.first?.id, isBusy: isBusy)
                }
            }
            if !model.startChecked {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Mirando qué tienes en este Mac…").foregroundStyle(Theme.secondary)
                }
                .padding(.vertical, 10)
            } else if rows.isEmpty {
                Text("No encontré ninguno. Comprueba la conexión a internet o abre Proveedores.")
                    .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.providersError {
                Text(error).font(.callout).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            Button("Otras formas: Ollama, tu clave o un código…", action: openProviders)
                .buttonStyle(.plain).font(.callout).foregroundStyle(Theme.alfalfaLight)
        }
        // Se abrió Ollama o se inició sesión fuera de la app: al volver se mira otra vez.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard options.contains(where: { $0.state == .closed || $0.state == .signedOut }) else { return }
            Task { await model.loadStart() }
        }
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var model: AppModel

    private var isBusy: Bool { model.connecting != nil || model.openingOllama }

    private var options: [StartOption] {
        StartOption.ordered(model.firstRun?.options ?? [], returning: !model.summaries.isEmpty || !model.hasNoModel)
    }

    private var rows: [StartRow.Content] {
        options.map(content) + (model.firstRun?.freeInOneClick.map { [free($0)] } ?? [])
    }

    // MARK: - Métodos privados

    private func content(_ option: StartOption) -> StartRow.Content {
        let label = option.model.map(model.label) ?? ""
        switch (option.state, option.id) {
        case (.ready, ModelProvider.claudeCode):
            return row(option, "terminal", "Ya está en este Mac, con tu cuenta.", "Usar")
        case (.ready, "ollama"):
            return row(option, "desktopcomputer", label, "Usar")
        case (.ready, _):
            return row(option, "key", label, "Usar")
        case (.closed, _):
            return row(option, "desktopcomputer", "Está en este Mac, pero cerrado.", "Abrir Ollama")
        case (.signedOut, ModelProvider.claudeCode):
            return row(option, "terminal", "Está en este Mac, sin sesión iniciada.", "Iniciar sesión…")
        case (.signedOut, _):
            return row(option, "desktopcomputer", "Está abierto, sin sesión iniciada ni modelos.", "Iniciar sesión…")
        case (.connects, _):
            return row(option, "person.crop.circle", "Con la cuenta que ya tienes; gasta de tu plan.", "Conectar")
        }
    }

    private func row(_ option: StartOption, _ symbol: String, _ detail: String, _ button: String) -> StartRow.Content {
        StartRow.Content(id: option.id, symbol: symbol, title: option.name, detail: detail, button: button) {
            await start(option)
        }
    }

    /// Un modelo gratis, con su aviso delante del botón. Con la clave ya guardada no hace falta el navegador.
    private func free(_ provider: FirstRunProvider) -> StartRow.Content {
        let name = provider.recommended ?? "", hasKey = model.modelIndex.isReady(name)
        return StartRow.Content(id: provider.id, symbol: "gift", title: "Gratis con \(provider.name)",
                                detail: provider.recommendedLabel ?? name, warning: model.firstRun?.dataNotice,
                                button: hasKey ? "Usar" : "Conectar") {
            if hasKey { model.begin(with: name) } else { await model.connect(provider.id) }
        }
    }

    private func start(_ option: StartOption) async {
        switch option.state {
        case .ready: if let name = option.model { model.begin(with: name) }
        case .closed: _ = await model.openOllama()
        case .signedOut where option.id == ModelProvider.claudeCode: await model.signInToClaudeCode()
        case .signedOut: _ = await model.openOllama(toSignIn: true)
        case .connects: await model.connect(option.id)
        }
    }
}

/// Una fila de `StartOptions`. Mientras espera al navegador o a Ollama, lo dice ella misma.
struct StartRow: View {

    struct Content: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        var warning: String?
        let button: String
        let run: () async -> Void
    }

    // MARK: - Propiedades

    let row: Content
    /// La primera: su botón va en verde.
    let isMain: Bool
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.symbol).font(.system(size: 15)).foregroundStyle(Theme.alfalfa)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.body.weight(.medium))
                if isWaiting {
                    waiting
                } else {
                    Text(row.detail).foregroundStyle(Theme.secondary)
                    if let warning = row.warning {
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    }
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if isWaiting { stop } else { button }
        }
        .padding(.vertical, 10)
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var model: AppModel

    private var isConnecting: Bool { model.connecting?.provider == row.id }

    private var isWaiting: Bool { isConnecting || (row.id == "ollama" && model.openingOllama) }

    @ViewBuilder private var button: some View {
        let run = { _ = Task { await row.run() } }
        Group {
            if isMain {
                Button(action: run) { Text(row.button).onAlfalfa() }.buttonStyle(.borderedProminent).tint(Theme.alfalfa)
            } else {
                Button(row.button, action: run)
            }
        }
        .disabled(isBusy)
        .accessibilityLabel("\(row.button), \(row.title)")
    }

    private var waiting: some View {
        HStack(spacing: 8) {
            Text(isConnecting ? "Autoriza AlfalfaCode en el navegador…" : "Abriendo Ollama…")
                .foregroundStyle(Theme.secondary)
            if let url = model.connecting?.url { Link("Abrir otra vez", destination: url) }
        }
    }

    private var stop: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            if isConnecting { Button("Cancelar") { model.cancelConnect() } }
        }
    }
}
