import SwiftUI

/// Los menús de la app: lo de cada día, con su atajo.
struct AppCommands: Commands {

    // MARK: - Propiedades

    @ObservedObject var model: AppModel
    let showFirstSteps: () -> Void

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Buscar actualización…") { model.checkForUpdate() }
        }
        // En el sitio de «Nueva ventana»: otra ventana enseñaba exactamente lo mismo.
        CommandGroup(replacing: .newItem) {
            Button("Nuevo encargo") { model.newTask() }
                .keyboardShortcut("n")
            Divider()
            // El mismo atajo que la barra lateral: lo que trae sin autorizar la carpeta en la que se trabaja.
            Button("Revisar lo importado sin autorizar…") { model.reviewImports() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(model.importFolder == nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Buscar sesiones…") { model.openSearch() }
                .keyboardShortcut("f")
        }
        CommandGroup(after: .sidebar) {
            Button("Mostrar u ocultar el panel") { model.toggleDetails() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(model.route == .antigravity)
        }
        CommandMenu("Sesión") {
            Button("Detener") { model.stopShown() }
                .keyboardShortcut(".")
                .disabled(!model.canStop)
            Divider()
            Button("Ver u ocultar el canvas del recorrido") { model.togglePath() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!model.canShowPath)
            Divider()
            Button("Sesión anterior") { model.openNeighbor(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Sesión siguiente") { model.openNeighbor(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        CommandGroup(after: .help) {
            Button("Primeros pasos") { showFirstSteps() }
        }
    }
}
