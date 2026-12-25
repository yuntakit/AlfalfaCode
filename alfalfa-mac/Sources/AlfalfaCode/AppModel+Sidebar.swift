import AlfalfaKit
import AppKit

/// Moverse por la app: qué se ve en la barra lateral, pasar de una sesión a otra y llevar el cursor a su sitio.
extension AppModel {

    // MARK: - Propiedades

    /// El apartado de lo que lanzaron otros agentes. Nace plegado: una línea, con cuántas hay.
    var agentsOpen: Bool {
        get { preferences.agentsOpen }
        set {
            objectWillChange.send()
            preferences.agentsOpen = newValue
        }
    }

    /// Lo que se está viendo trabaja y se puede detener desde aquí.
    var canStop: Bool {
        if route == .antigravity { return antigravity.runningTask != nil }
        guard let session = shownSession(at: route) else { return false }
        return session.timeline.status.isRunning && !session.runningElsewhere
    }

    /// La fila de lo que se está viendo.
    var shownRow: SidebarRow? { groups.lazy.flatMap(\.rows).first { $0.route == self.route } }

    // MARK: - Métodos públicos

    /// Al buscar se abre todo: si no, lo encontrado en una carpeta plegada no se vería.
    func isCollapsed(_ group: SidebarGroup) -> Bool {
        guard search.isEmpty else { return false }
        return group.isAgents ? !agentsOpen : collapsedFolders.contains(group.folder)
    }

    func toggle(_ group: SidebarGroup) {
        guard search.isEmpty else { return }
        if group.isAgents {
            agentsOpen.toggle()
        } else if collapsedFolders.remove(group.folder) == nil {
            collapsedFolders.insert(group.folder)
        }
    }

    /// Las filas de un grupo como se pintan: cada sesión hija, debajo de su madre.
    func nested(_ rows: [SidebarRow]) -> [(row: SidebarRow, depth: Int)] {
        SessionFamily.nest(rows, id: \.sessionID, parent: parentID(of:))
    }

    /// La siguiente (1) o la anterior (−1) de las que se ven en la barra lateral.
    func openNeighbor(_ step: Int) {
        // Con la tecla mantenida, cada paso abriría una sesión entera.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        let rows = groups.flatMap { group in
            let visible = !isCollapsed(group)
            return nested(group.rows).map { (route: $0.row.route, visible: visible) }
        }
        let here = rows.firstIndex { $0.route == route }
        if let next = SidebarOrder.neighbor(of: here, step: step, visible: rows.map(\.visible)) {
            route = rows[next].route
        }
        MainWindow.show()
    }

    func newTask() {
        route = .new
        focusComposer()
        MainWindow.show()
    }

    /// El cursor, al cuadro de escribir de lo que se está viendo.
    func focusComposer() { composerCalls += 1 }

    func openSearch() {
        searching = true
        searchCalls += 1
        MainWindow.show()
    }

    func closeSearch() {
        searching = false
        search = ""
        contentSearch = nil
        focusComposer()
    }

    /// Intro en «Buscar»: la primera sesión que encaja por el título o, si no hay, por lo que se dijo en ella.
    func openFirstResult() {
        guard !search.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let row = groups.first.flatMap({ nested($0.rows).first?.row }) {
            route = row.route
        } else if let hit = contentSearch?.hits.first {
            open(hit)
        }
    }

    /// Esconde o enseña el panel de la derecha. Si la terminal o el navegador ocupan su sitio, los cierra y lo enseña.
    func toggleDetails() {
        guard route != .antigravity else { return }
        let session = shownSession(at: route)
        let terminals = session.map { TerminalHub.shared.terminals(for: $0) }
        if terminals?.isOpen == true || session?.browser?.isPanelOpen == true {
            terminals?.close()
            session?.browser?.isPanelOpen = false
            preferences.panelHidden = false
        } else {
            preferences.panelHidden.toggle()
        }
    }

    /// Enseña el panel de la derecha si no se ve: escondido, o con la terminal o el navegador en su sitio.
    func showDetails() {
        let session = shownSession(at: route)
        session.map { TerminalHub.shared.terminals(for: $0) }?.close()
        session?.browser?.isPanelOpen = false
        preferences.panelHidden = false
    }

    /// La sesión que se ve tiene más de un paso que enseñar.
    var canShowPath: Bool { route != .antigravity && shownSession(at: route)?.timeline.path.isWorthShowing == true }

    func togglePath() {
        guard canShowPath else { return }
        shownSession(at: route)?.board.isOpen.toggle()
    }

    /// ⌥⌘R en la ventana principal. No se deja al menú, como ⌘.: seguía apagado aunque la sesión ya tuviera pasos.
    func togglePath(from window: NSWindow?) -> Bool {
        guard canShowPath, let window, MainWindow.isMain(window), window.attachedSheet == nil else { return false }
        togglePath()
        return true
    }

    /// Lo mismo que el botón de detener de lo que se está viendo.
    func stopShown() {
        if route == .antigravity { antigravity.cancelTurn() } else { shownSession(at: route)?.stop() }
    }

    /// ⌘. en la ventana principal. No se deja al menú: SwiftUI no lo pone al día hasta que se abre, y «Detener» podía
    /// seguir apagado con un agente trabajando. En una hoja o en otra ventana, ⌘. es Cancelar.
    func stop(from window: NSWindow?) -> Bool {
        guard canStop, let window, MainWindow.isMain(window), window.attachedSheet == nil else { return false }
        stopShown()
        return true
    }
}
