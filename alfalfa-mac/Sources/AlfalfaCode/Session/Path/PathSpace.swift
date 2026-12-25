import AlfalfaKit
import SwiftUI

/// La conversación y, si se abre, el canvas del recorrido encima. La conversación sigue debajo, sin poder pulsarse: al
/// volver está donde se dejó.
struct PathSpace<Conversation: View>: View {

    // MARK: - Propiedades

    @ObservedObject var session: LiveSession
    @ObservedObject var board: PathBoard
    let isWorking: Bool
    @ViewBuilder let conversation: () -> Conversation

    var body: some View {
        let isOpen = board.isOpen && session.timeline.path.isWorthShowing
        conversation()
            // Tapada, ⌘↩ aprobaría un permiso que no se ve.
            .disabled(isOpen).accessibilityHidden(isOpen)
            .overlay { if isOpen { canvas } }
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var app: AppModel

    private var canvas: some View {
        VStack(spacing: 0) {
            PathCanvas(path: session.timeline.path, isWorking: isWorking, activity: session.currentActivity, board: board) { step in
                board.selected = step
                if step != nil { app.showDetails() }
            }
            // Debajo y no encima: así no tapa ninguna tarjeta, ni se mueven al llegar.
            if let request = session.timeline.pendingPermissions.first { permission(request) }
        }
        .background(Theme.background)
        .onAppear(perform: refresh)
        .onChange(of: session.timeline.path) { refresh() }
    }

    /// El agente está parado hasta que se le conteste, y la pregunta está en la conversación. En una columna estrecha se
    /// quita el motivo y, si hace falta, el aviso se queda en la mano: el botón se lee siempre entero.
    private func permission(_ request: PermissionRequest) -> some View {
        let notice = Label("Espera tu permiso", systemImage: "hand.raised").fixedSize()
        return ViewThatFits(in: .horizontal) {
            answering(request) {
                notice
                Text(TextPreview.line(request.purpose, limit: 160)).foregroundStyle(Theme.secondary).lineLimit(1)
                    .frame(idealWidth: 90, maxWidth: .infinity, alignment: .leading)
            }
            answering(request) { notice }
            answering(request) { notice.labelStyle(.iconOnly) }
        }
        .font(.callout)
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.cardBorder))
        .help(TextPreview.line(request.purpose, limit: 400))
        .frame(maxWidth: Theme.column).padding(.horizontal, 40).padding(.bottom, 10)
    }

    private func answering(_ request: PermissionRequest, @ViewBuilder _ notice: () -> some View) -> some View {
        HStack(spacing: 10) {
            notice().foregroundStyle(Theme.warning)
            Spacer(minLength: 0)
            Button("Ver y contestar") { board.go(to: session.timeline.items.last { $0.isPending(request.id) }?.id) }
                .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Theme.dark).fixedSize()
                .padding(.horizontal, 11).frame(height: 26).background(Theme.light, in: RoundedRectangle(cornerRadius: 7))
        }
    }

    // MARK: - Métodos privados

    private func refresh() {
        board.refresh(session.timeline, copies: session.sessionID.map { SessionCopies(sessionID: $0, project: session.cwd.path) })
    }
}

/// Lo que va a la derecha: el panel de siempre o, con el canvas abierto, el paso que se mira.
struct PathSidePanel<Panel: View>: View {
    @ObservedObject var session: LiveSession
    @ObservedObject var board: PathBoard
    let isWorking: Bool
    @ViewBuilder let panel: () -> Panel

    var body: some View {
        if board.isOpen, session.timeline.path.isWorthShowing {
            PathPanel(path: session.timeline.path, isWorking: isWorking, activity: session.currentActivity, folder: session.cwd,
                      board: board)
        } else {
            panel()
        }
    }
}

private extension TimelineItem {
    func isPending(_ id: String) -> Bool {
        if case let .permission(_, request, .pending) = self { return request.id == id }
        return false
    }
}

extension LiveSession {
    /// Lo que hace el agente ahora mismo, como en la fila viva de la conversación; nil si no trabaja.
    var currentActivity: LiveActivity? {
        guard timeline.status.isRunning || runningElsewhere else { return nil }
        let isWaiting = timeline.status == .waitingPermission
        for item in timeline.items.reversed() {
            switch item {
            case let .events(_, events) where ToolCalls.hasCalls(in: events):
                return .of(group: events, waiting: isWaiting, preparing: timeline.preparingUndo)
            case .user, .agent:
                return isWaiting ? LiveActivity(phase: .waiting, phrase: LiveActivity.waitingPhrase, since: nil)
                    : .thinking(since: timeline.thinkingSince, preparing: timeline.preparingUndo)
            default: continue
            }
        }
        return .thinking(since: timeline.thinkingSince)
    }
}
