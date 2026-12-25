import AlfalfaKit
import SwiftUI

/// Lo que una fila de la conversación enseña de la sesión, además de su propio elemento.
struct ItemFacts: Equatable {
    struct Work: Equatable {
        var waiting = false
        var preparing: String?
        var waitingFor: String?
    }

    /// Es el permiso que responde a ⌘↩.
    var isFirstPending = false
    /// Una respuesta a la que no le sigue más trabajo.
    var closesRun = false
    /// La respuesta que el agente está escribiendo.
    var writing = false
    /// Cuándo se envió o llegó el mensaje.
    var time: Double?
    /// Se puede volver a este mensaje o bifurcar desde él.
    var canBranch = false
    /// El fallo con el que acabó la conversación: se puede reintentar desde él.
    var canRetry = false
    /// El grupo de llamadas en marcha; nil en los terminados.
    var work: Work?
    /// El paso del plan que empieza en este grupo.
    var step: Step?

    struct Step: Equatable {
        var title: String
        var state: PathStepState
        /// Se acaba de llegar a él desde la miga de pan o el canvas.
        var isArrival = false
    }
}

/// Dónde empieza en la conversación un paso del plan: ahí lleva la miga de pan.
private struct StepHeading: View {
    let step: ItemFacts.Step

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            StepDot(state: step.state).padding(.leading, 3).alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            Text(step.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Por fuera de su sitio, para que al iluminarse no se mueva nada.
        .background {
            if step.isArrival { RoundedRectangle(cornerRadius: 7).fill(Theme.selection).padding(.horizontal, -7).padding(.vertical, -4) }
        }
        // Algo de aire: al ir a él queda arriba del todo.
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Paso: \(step.title), \(step.state.spoken)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Un elemento de la conversación: mensaje, respuesta, registro de trabajo, permiso, aviso,
/// resumen de fin de turno, ficha de información o marca de compactación o de deshacer.
///
/// No observa la sesión: con cientos de mensajes, cada paso del agente los repintaba todos. Se repinta si
/// cambia su elemento o lo que enseña de la sesión (`facts`); las tarjetas con botones la observan ellas.
struct ItemView: View, Equatable {

    nonisolated static func == (lhs: ItemView, rhs: ItemView) -> Bool {
        lhs.item == rhs.item && lhs.facts == rhs.facts && lhs.session === rhs.session
    }

    // MARK: - Propiedades

    let item: TimelineItem
    let session: LiveSession
    let app: AppModel
    let facts: ItemFacts

    var body: some View {
        switch item {
        case let .user(itemID, text, queued):
            userMessage(itemID: itemID, text: text, queued: queued)
        case let .agent(id, text):
            VStack(alignment: .leading, spacing: 14) {
                AgentMessage(id: id, text: text, folder: session.cwd, writing: facts.writing ? session.writing : .none)
                if facts.closesRun { AgentActions(text: text, time: facts.time) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case let .events(_, events):
            VStack(alignment: .leading, spacing: 2) {
                if let step = facts.step { StepHeading(step: step) }
                WorkLog(events: events, running: facts.work != nil, waiting: facts.work?.waiting ?? false,
                        preparing: facts.work?.preparing, waitingFor: facts.work?.waitingFor, expanded: $expanded)
                    // Sólo se vuelve a pintar si cambia su grupo: abrirlo o cerrarlo no vuelve a medir las
                    // llamadas desplegadas (colgaba la app con salidas largas).
                    .equatable()
            }
        case let .permission(_, request, state):
            PermissionCard(request: request, state: state, session: session, isFirstPending: facts.isFirstPending)
        case let .notice(_, text):
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .failure(_, text):
            FailureCard(text: text, canRetry: facts.canRetry, session: session)
        case let .wrapUp(id, wrapUp, answered):
            WrapUpCard(wrapUp: wrapUp, answered: answered, session: session) { session.dismissWrapUp(id) }
        case let .info(_, title, rows):
            info(title: title, rows: rows)
        case let .conclusion(_, text):
            // Pegada al grupo de encima y a su altura: es cómo acabó.
            Text(MarkdownText.inline(text)).font(Theme.body).foregroundStyle(Theme.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 23).padding(.top, -14)
        case let .compaction(_, compaction):
            CompactionMarker(compaction: compaction)
        case let .priceWarning(_, warning, answered):
            PriceWarningCard(warning: warning, answered: answered, session: session)
        case let .undo(_, step, redone):
            UndoMarker(step: step, redone: redone, session: session)
        case let .learning(_, proposal, state):
            LearningCard(proposal: proposal, state: state, session: session)
        case let .importNotice(_, notice, authorized):
            ImportNoticeCard(notice: notice, authorized: authorized, session: session)
        case let .screen(_, screen, live):
            ScreenView(screen: screen, live: live, session: session)
        }
    }

    // MARK: - Propiedades privadas

    @State private var expanded = false

    // MARK: - Métodos privados

    private func userMessage(itemID: Int, text: String, queued: Bool) -> some View {
        HStack {
            Spacer(minLength: 120)
            VStack(alignment: .trailing, spacing: 4) {
                let parts = ImageTags.split(text)
                if !parts.images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(parts.images, id: \.self) { path in
                            Thumbnail(url: URL(fileURLWithPath: path), size: 96).help(path)
                        }
                    }
                }
                if !parts.files.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(parts.files, id: \.self) { path in FileChip(url: URL(fileURLWithPath: path)) }
                    }
                }
                if !parts.text.isEmpty {
                    Text(parts.text).font(Theme.body).lineSpacing(Theme.bodyLineSpacing).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18).padding(.vertical, 13)
                        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 20))
                }
                if queued {
                    QueuedActions(text: text, itemID: itemID, session: session)
                } else {
                    UserActions(text: parts.text, itemID: itemID, session: session, app: app, time: facts.time,
                                canBranch: facts.canBranch)
                }
            }
            .opacity(queued ? 0.7 : 1)
        }
    }

    private func info(title: String, rows: [InfoRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(row.name).foregroundStyle(Theme.muted)
                        Text(row.value).foregroundStyle(Theme.secondary).textSelection(.enabled)
                    }
                }
            }
            .font(.system(size: 13))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
    }
}

/// Una respuesta del agente. Mientras la escribe, el texto llega por `writing` y sólo se repinta ella.
private struct AgentMessage: View {
    let id: Int
    let text: String
    let folder: URL
    @ObservedObject var writing: WritingText

    var body: some View {
        MarkdownView(text: writing.current.flatMap { $0.item == id ? $0.text : nil } ?? text, folder: folder)
    }
}
