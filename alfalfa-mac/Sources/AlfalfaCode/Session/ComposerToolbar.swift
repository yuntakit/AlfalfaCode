import AlfalfaKit
import SwiftUI

/// La bandeja del cuadro de composición: modelo, esfuerzo y modo de la sesión, avisos de
/// subagentes, procesos y compactación, y el estado del turno.
struct ComposerToolbar: View {

    // MARK: - Propiedades

    @ObservedObject var session: LiveSession

    var body: some View {
        // Lo que no cabe baja entero a otra línea; los avisos y el estado se quedan con lo que sobra de la suya.
        WrappingRow(spacing: 2, lineSpacing: 4) {
            modelMenu
            effortMenu
            ModeMenu(mode: session.mode, help: changeHelp("Modo de permisos")) {
                session.change(mode: $0)
            }
            if session.readOnly {
                Label("Solo lectura", systemImage: "lock.fill").foregroundStyle(Theme.alfalfaLight)
                    .lineLimit(1).frame(height: 26)
            }
            FittingWidth(minWidth: CGFloat(Self.width(status.text)), alignment: .trailing) { ending(in: $0) }.fillsRow()
        }
        .foregroundStyle(Theme.secondary)
    }

    // MARK: - Propiedades privadas

    @EnvironmentObject private var app: AppModel

    /// Modelo y esfuerzo de la sesión: se pueden cambiar en cualquier momento y valen desde el
    /// siguiente turno, como /model en Codex.
    private var modelMenu: some View {
        Menu {
            ModelMenuItems(app: app, groups: groups, selected: session.model) { name in
                app.choose(name) { session.change(model: $0) }
            }
        } label: {
            TrayLabel(text: app.label(for: session.model), filled: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Modelo")
        .accessibilityValue(app.label(for: session.model))
        .help(changeHelp("Modelo de la sesión"))
        .disabled(session.runningElsewhere)
    }

    private var effortMenu: some View {
        Menu {
            ForEach(Presentation.efforts, id: \.value) { effort in
                Button { session.change(effort: effort.value) } label: {
                    if effort.value == session.effort {
                        Label(effort.label, systemImage: "checkmark")
                    } else {
                        Text(effort.label)
                    }
                }
            }
        } label: {
            TrayLabel(text: Presentation.effortLabel(session.effort))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Esfuerzo")
        .accessibilityValue(Presentation.effortLabel(session.effort))
        .help(changeHelp("Esfuerzo de la sesión"))
        .disabled(session.runningElsewhere)
    }

    private var groups: [(provider: String, names: [String])] {
        let all = app.modelGroups
        let listed = app.modelIndex.listed(session.model)
        if all.contains(where: { $0.names.contains(listed) }) { return all }
        return [(Presentation.provider(of: session.model), [session.model])] + all
    }

    /// Un aviso del pie. Con lo que ocupa su texto se sabe si cabe sin tener que montarlo.
    private struct Hint: Identifiable {
        /// El icono, que es distinto en cada uno.
        let id: String
        let text: String
        /// Donde no cabe el texto; vacío, sólo el icono.
        let short: String
        let help: String
        /// Lo que lee VoiceOver, si no es el texto.
        var label: String?
        var color = Theme.secondary
        var enabled = true
        var action: (() -> Void)?
    }

    private static let awakeSymbol = "cup.and.saucer"

    private var hints: [Hint] { [subagentsHint, processesHint, compactionHint, awakeHint].compactMap { $0 } }

    /// «2 subagentes trabajando»; el panel de la derecha enseña sus pasos.
    private var subagentsHint: Hint? {
        let working = session.timeline.workingSubagents
        guard !working.isEmpty else { return nil }
        let text = working.count == 1 ? "1 subagente trabajando" : "\(working.count) subagentes trabajando"
        return Hint(id: "person.2", text: text, short: "\(working.count)",
                    help: ([text] + working.map { $0.id + " · " + $0.name }).joined(separator: "\n"))
    }

    /// «1 proceso en segundo plano», como el aviso de Codex; un clic los lista.
    private var processesHint: Hint? {
        let count = session.timeline.liveProcesses.count
        guard count > 0 else { return nil }
        let text = count == 1 ? "1 proceso en segundo plano" : "\(count) procesos en segundo plano"
        return Hint(id: "terminal", text: text, short: "\(count)",
                    help: text + ". Siguen abiertos aunque acabe el turno. /procesos los lista y /cerrar-procesos los "
                        + "cierra; también desde el panel.",
                    action: { session.showProcesses() })
    }

    /// Mientras el arnés tiene de verdad la aserción de energía de macOS.
    private var awakeHint: Hint? {
        guard session.timeline.keepingAwake else { return nil }
        return Hint(id: Self.awakeSymbol, text: "Mac despierto", short: "",
                    help: "Mac despierto: AlfalfaCode no deja que el Mac se duerma por inactividad mientras trabaja. Con "
                        + "la tapa cerrada y sin corriente se duerme igual. Se cambia en Ajustes ▸ General.",
                    label: "Manteniendo el Mac despierto mientras trabaja")
    }

    /// Desde el 80 % del umbral, cuánto falta para la compactación automática; un clic compacta.
    private var compactionHint: Hint? {
        let timeline = session.timeline
        guard let progress = timeline.compactionProgress, progress >= 0.8, let left = timeline.tokensUntilCompaction
        else { return nil }
        let percent = "\(Int(((1 - progress) * 100).rounded())) %"
        return Hint(id: "arrow.down.right.and.arrow.up.left",
                    text: left == 0 ? "Se compactará en la siguiente respuesta" : percent + " hasta compactar",
                    short: percent,
                    help: "Quedan \(ContextFormat.tokens(left)) tokens hasta la compactación automática. "
                        + "Pulsa para compactar ya.",
                    color: progress >= 0.95 ? Theme.warning : Theme.secondary, enabled: session.canCompact,
                    action: { session.compact() })
    }

    private var status: (text: String, color: Color) {
        switch session.timeline.status {
        case .interrupted: return ("● Interrumpida · se puede reanudar", Theme.warning)
        case .failed: return ("● fallida", Theme.danger)
        case .completed: return ("● completada", Theme.alfalfa)
        case .waitingPermission: return ("● esperando permiso", Theme.warning)
        case .blocked: return ("● bloqueada", Theme.warning)
        case .idle: return ("● listo", Theme.alfalfa)
        case let other: return ("● " + other.label, Theme.alfalfa)
        }
    }

    // MARK: - Métodos privados

    /// Los avisos y el estado, con lo que quepa en `room`. Los avisos ceden el sitio: primero «Mac despierto» se queda
    /// en su icono, luego todos en su icono y su número y, en lo más estrecho, salen de aquí; están también en el
    /// panel. Sin esto SwiftUI los partía cada pocas letras.
    private func ending(in room: CGFloat) -> some View {
        let hints = hints, status = status, spacing = 16.0
        let end = Self.width(status.text)
        func width(_ short: (Hint) -> Bool) -> Double {
            hints.map { Self.width(short($0) ? $0.short : $0.text) + 28 + spacing }.reduce(end, +)
        }
        let level = RowWrapping.firstFitting([width { _ in false }, width { $0.id == Self.awakeSymbol },
                                              width { _ in true }, end], in: Double(room))
        return HStack(spacing: spacing) {
            if level < 3 {
                ForEach(hints) { view($0, short: level == 2 || (level == 1 && $0.id == Self.awakeSymbol)) }
            }
            Text(status.text).foregroundStyle(status.color)
        }
    }

    @ViewBuilder private func view(_ hint: Hint, short: Bool) -> some View {
        let text = short ? hint.short : hint.text
        Group {
            if let action = hint.action {
                Button(action: action) { Label(text, systemImage: hint.id) }.buttonStyle(.plain).disabled(!hint.enabled)
            } else if text.isEmpty {
                Image(systemName: hint.id)
            } else {
                Label(text, systemImage: hint.id)
            }
        }
        .foregroundStyle(hint.color).help(hint.help).accessibilityLabel(hint.label ?? hint.text)
    }

    /// Lo que ocupa un texto del pie en una línea.
    private static func width(_ text: String) -> Double {
        // Hacia arriba: con el ancho justo, el redondeo al píxel cortaba la última letra.
        Double((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: Theme.traySize)]).width
            .rounded(.up)) + 1
    }

    /// Con un turno en marcha, el cambio vale desde el siguiente; si no, la ayuda normal.
    private func changeHelp(_ idle: String) -> String {
        session.timeline.status.isRunning ? "El cambio vale desde el siguiente turno" : idle
    }
}
