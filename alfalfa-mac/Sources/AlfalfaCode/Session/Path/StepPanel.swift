import AlfalfaKit
import SwiftUI

/// El panel de la derecha mientras se ve el canvas: el paso elegido o, sin ninguno, todo el recorrido.
struct PathPanel: View {

    // MARK: - Propiedades

    let path: SessionPath
    let isWorking: Bool
    let activity: LiveActivity?
    let folder: URL
    @ObservedObject var board: PathBoard

    var body: some View {
        FillingSpace {
            ScrollView {
                Group {
                    if let step = board.selected.flatMap({ path.steps[safe: $0] }) {
                        StepPanel(step: step, path: path, state: path.state(of: step, isWorking: isWorking),
                                  activity: step.id == path.current && isWorking ? activity : nil,
                                  detail: board.details[step.id], outcome: board.outcome, folder: folder, board: board)
                            // Al elegir otro, sus filas empiezan plegadas y desde arriba.
                            .id(step.id)
                    } else {
                        PathOverview(path: path, isWorking: isWorking, board: board)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(board.selected)
        }
        .background(Theme.background)
        .accessibilityLabel("Detalle del recorrido")
    }
}

/// Un paso por dentro: a qué llegó, qué cambió, qué falló, qué ejecutó y en qué se fue el tiempo.
private struct StepPanel: View {

    // MARK: - Constantes

    /// Las órdenes que se enseñan antes de «Ver las 17 restantes».
    private static let shownCommands = 5
    private static let shownNotes = 4

    // MARK: - Propiedades

    let step: PathStep
    let path: SessionPath
    let state: PathStepState
    let activity: LiveActivity?
    let detail: StepDetail?
    let outcome: [StepFile]?
    let folder: URL
    let board: PathBoard

    @AppStorage("recorrido.notas.abierto") private var notesOpen = true
    @AppStorage("recorrido.motivo.abierto") private var reasonOpen = true
    @AppStorage("recorrido.cambios.abierto") private var changesOpen = true
    @AppStorage("recorrido.fallos.abierto") private var failuresOpen = true
    @AppStorage("recorrido.ordenes.abierto") private var commandsOpen = true
    @AppStorage("recorrido.imagenes.abierto") private var imagesOpen = true
    @AppStorage("recorrido.subagentes.abierto") private var agentsOpen = true
    @AppStorage("recorrido.tiempo.abierto") private var timeOpen = true
    @State private var allCommands = false
    @State private var allNotes = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            if says { separated { PanelSection(title: step.conclusion == nil ? "Notas" : "Conclusión", open: $notesOpen) { notes } } }
            if let reason = step.reason, reason != step.conclusion {
                separated {
                    PanelSection(title: step.newPlan == nil ? "Por qué añadió este paso" : "Por qué cambió de plan", open: $reasonOpen) {
                        SaidText(reason)
                    }
                }
            }
            if let detail { work(detail) } else { separated { ProgressView().controlSize(.small) } }
        }
    }

    // MARK: - Cabecera

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StepDot(state: state).alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            VStack(alignment: .leading, spacing: 5) {
                Text(step.title).font(.title3.weight(.semibold)).foregroundStyle(Theme.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach([when, amount].compactMap { $0 }, id: \.self) { line in
                    Text(line).font(.callout).monospacedDigit().foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let item = path.item(of: step.id) {
                    Button { board.go(to: item) } label: {
                        Label("Ir a ese momento", systemImage: "arrow.turn.down.left").font(.callout.weight(.medium))
                            .padding(.horizontal, 11).frame(height: 28)
                            .background(Theme.control, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain).padding(.top, 6)
                    .help("Vuelve a la conversación, donde empieza este paso")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(step.title), \(state.spoken)")
    }

    /// «De 19:14 a 19:36, en 2 veces».
    private var when: String? {
        if let companion = path.companion(of: step) { return "Se hizo junto con «\(companion.shortTitle)»" }
        guard let start = step.start, start > 0 else { return nil }
        // Sin nadie trabajando, el que quedó a medias llega hasta lo último que pasó.
        let end = (step.end ?? (state == .current ? nil : max(start, path.clock))).map(Self.hour)
        let from = Self.hour(start), article = Int(from.prefix(while: \.isNumber)) == 1 ? "la" : "las"
        let span = end.map { $0 == from ? "A \(article) \(from)" : "De \(from) a \($0)" } ?? "Desde \(article) \(from)"
        return span + (step.visits.count > 1 ? ", en \(step.visits.count) veces" : "")
    }

    /// «22 min · 49 acciones · 1,2M tokens · 0,31 $».
    private var amount: String? {
        var parts: [String] = []
        if step.worked >= 1 { parts.append(PathStep.roughly(step.worked)) }
        if let detail, detail.actions > 0 { parts.append(detail.actions == 1 ? "1 acción" : "\(detail.actions) acciones") }
        if let tokens = step.tokens, tokens > 0 { parts.append(ContextFormat.tokens(tokens) + " tokens") }
        if let cost = step.cost, cost > 0 { parts.append(CatalogFormat.cost(cost)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Lo que contó

    private var says: Bool {
        activity != nil || step.conclusion != nil || !step.notes.isEmpty || !path.returns(from: step.id).isEmpty || leftHalfway != nil
    }

    /// Por qué se quedó a medias, si fue por el plan siguiente.
    private var leftHalfway: String? {
        guard state == .halfDone else { return nil }
        switch path.steps[safe: step.id + 1]?.newPlan {
        case .compaction: return "Se quedó a medias: se compactó el contexto y rehízo el plan."
        case .message: return "Se quedó a medias: con tu mensaje, hizo otro plan."
        case .other: return "Se quedó a medias: cambió de plan."
        case nil: return nil
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let activity {
                HStack(spacing: 7) {
                    AlfalfaActivityIcon(phase: activity.phase, size: 15)
                    Text(activity.phrase).font(.callout).lineLimit(2)
                        .foregroundStyle(activity.phase == .waiting ? Theme.warning : Theme.alfalfa)
                }
            }
            if let leftHalfway { Text(leftHalfway).font(.callout).foregroundStyle(Theme.warning) }
            ForEach(path.returns(from: step.id), id: \.to) { ReturnRow(back: $0, path: path, board: board) }
            if let conclusion = step.conclusion { SaidText(conclusion) }
            let shown = allNotes ? step.notes[...] : step.notes.suffix(Self.shownNotes)
            if shown.count < step.notes.count {
                MoreButton("Ver las \(step.notes.count - shown.count) anteriores") { allNotes = true }
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, note in
                VStack(alignment: .leading, spacing: 1) {
                    if note.time > 0 { Text(Self.hour(note.time)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted) }
                    SaidText(note.text, isMain: false)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Lo que hizo

    @ViewBuilder private func work(_ detail: StepDetail) -> some View {
        if !detail.files.isEmpty {
            separated {
                PanelSection(title: "Cambios", open: $changesOpen, trailing: { LineCount(added: detail.added, removed: detail.removed).font(.callout) },
                             content: { FileList(files: detail.files, outcome: outcome) })
            }
        }
        if !detail.failures.isEmpty || detail.repeats > 0 {
            separated {
                PanelSection(title: "Fallos", open: $failuresOpen, trailing: {
                    if detail.failureCount > 0 {
                        Text("\(detail.failureCount)").font(.callout).monospacedDigit().foregroundStyle(Theme.danger)
                    }
                }, content: { failures(detail) })
            }
        }
        if !detail.commands.isEmpty {
            separated {
                PanelSection(title: "Órdenes y pruebas", open: $commandsOpen, trailing: { number(detail.commands.count) },
                             content: { commands(detail.commands) })
            }
        }
        if !detail.images.isEmpty {
            separated {
                PanelSection(title: "Imágenes", open: $imagesOpen, trailing: { number(detail.images.count) },
                             content: { images(detail.images) })
            }
        }
        if !detail.agents.isEmpty {
            separated {
                PanelSection(title: "Subagentes", open: $agentsOpen, trailing: { number(detail.agents.count) }) {
                    VStack(alignment: .leading, spacing: 4) { ForEach(detail.agents) { CommandRow(call: $0) } }
                }
            }
        }
        if !detail.time.isEmpty {
            separated {
                PanelSection(title: "Tiempo", open: $timeOpen, trailing: { TimeTotal(seconds: step.worked) },
                             content: { TimeShares(shares: detail.time, waited: step.waited) })
            }
        }
    }

    private func failures(_ detail: StepDetail) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(detail.failures) { FailureRow(failure: $0) }
            if detail.repeats > 0 {
                Text(detail.repeats == 1 ? "AlfalfaCode frenó una llamada repetida"
                     : "AlfalfaCode frenó \(detail.repeats) llamadas repetidas")
                    .font(.callout).foregroundStyle(Theme.secondary).padding(.leading, 21)
                    .help("El agente repetía la misma llamada sin que cambiara nada, y no se ejecutó otra vez")
            }
        }
    }

    private func commands(_ commands: [ToolCall]) -> some View {
        let shown = allCommands ? commands[...] : commands.prefix(Self.shownCommands)
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(shown) { CommandRow(call: $0) }
            if shown.count < commands.count {
                let left = commands.count - shown.count
                MoreButton(left == 1 ? "Ver la que falta" : "Ver las \(left) restantes") { allCommands = true }.padding(.leading, 21)
            }
        }
    }

    private func images(_ images: [StepImage]) -> some View {
        let places = images.map { MarkdownMedia.resolve($0.path, folder: folder) }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                ImageRow(image: image, url: places[index], all: places.compactMap { $0 })
            }
        }
    }

    // MARK: - Métodos privados

    private static func hour(_ time: Double) -> String {
        Date(timeIntervalSince1970: time).formatted(date: .omitted, time: .shortened)
    }

    private func number(_ value: Int) -> some View {
        Text("\(value)").font(.callout).monospacedDigit().foregroundStyle(Theme.muted)
    }
}

/// Sin ningún paso elegido: cómo avanzó la sesión, a qué volvió y qué quedó al final.
private struct PathOverview: View {

    // MARK: - Propiedades

    let path: SessionPath
    let isWorking: Bool
    @ObservedObject var board: PathBoard

    @AppStorage("recorrido.avance.abierto") private var progressOpen = true
    @AppStorage("recorrido.final.abierto") private var outcomeOpen = true
    @AppStorage("recorrido.tiempo.abierto") private var timeOpen = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Todo el recorrido").font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
            totals.font(.callout).monospacedDigit().foregroundStyle(Theme.muted).padding(.top, 5)
            separated { PanelSection(title: "Cómo avanzó", open: $progressOpen) { progress } }
            if let files = board.outcome, !files.isEmpty {
                separated {
                    PanelSection(title: isWorking ? "Lo que ha cambiado" : "Lo que quedó al final", open: $outcomeOpen) {
                        FileList(files: files, outcome: nil)
                    }
                }
            }
            if !shares.isEmpty {
                separated {
                    PanelSection(title: "Tiempo", open: $timeOpen, trailing: { TimeTotal(seconds: worked) },
                                 content: { TimeShares(shares: shares, waited: path.steps.reduce(0) { $0 + $1.waited }) })
                }
            }
        }
    }

    // MARK: - Propiedades privadas

    private var worked: Double { path.steps.reduce(0) { $0 + $1.worked } }
    private var details: [StepDetail] { path.steps.compactMap { board.details[$0.id] } }

    private var shares: [StepShare] { StepShare.total(details) }

    private var totals: some View {
        let actions = details.reduce(0) { $0 + $1.actions }, failures = details.reduce(0) { $0 + $1.failureCount }
        return HStack(spacing: 0) {
            Text(PathStep.roughly(worked) + (actions > 0 ? " · \(actions) acciones" : ""))
            if failures > 0 { Text(" · "); Text(failures == 1 ? "1 fallo" : "\(failures) fallos").foregroundStyle(Theme.danger) }
        }
    }

    private var progress: some View {
        let added = path.steps.filter(\.isAdded).count
        return VStack(alignment: .leading, spacing: 9) {
            Text("\(path.steps.count) pasos" + (path.plans > 1 ? " en \(path.plans) planes" : "")
                 + (path.pending.isEmpty ? "" : path.pending.count == 1 ? "; queda 1" : "; quedan \(path.pending.count)")
                 + (added == 0 ? "." : added == 1 ? ". Añadió 1 sobre la marcha." : ". Añadió \(added) sobre la marcha."))
            ForEach(path.steps.filter { $0.newPlan != nil }) { step in
                StepLink(step: step, board: board) {
                    Text((step.newPlan?.label ?? "") + ", en «\(step.shortTitle)»").foregroundStyle(Theme.secondary)
                }
            }
            ForEach(Array(path.returns.enumerated()), id: \.offset) { _, back in
                StepLink(step: path.steps[back.from], board: board) {
                    Text("En «\(path.steps[back.from].shortTitle)» \(back.label), de «\(path.steps[back.to].shortTitle)»")
                        .foregroundStyle(Theme.warning)
                }
            }
            if !path.dropped.isEmpty {
                Text("No llegó a empezar: " + path.dropped.map { "«\($0)»" }.joined(separator: ", ") + ".")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .font(.callout).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Piezas

/// Cada parte del panel, con la línea que la separa de la de arriba.
@MainActor private func separated(@ViewBuilder _ content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 0) {
        Divider().overlay(Theme.border).padding(.vertical, 14)
        content()
    }
}

/// Lo que dijo el agente, con sus negritas y su código, y acotado: el informe final de un encargo puede ser enorme.
private struct SaidText: View {
    private let text: String
    private let isMain: Bool

    init(_ text: String, isMain: Bool = true) {
        self.text = text
        self.isMain = isMain
    }

    var body: some View {
        Text(MarkdownText.inline(TextPreview(text, maxLines: 14, maxLineLength: 700).shown)).font(isMain ? .body : .callout)
            .foregroundStyle(isMain ? Theme.text : Theme.secondary).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// «Volvió a cambiar carrito.py, de «Sumar el total»»: al pulsarlo, ese paso.
private struct ReturnRow: View {
    let back: PathReturn
    let path: SessionPath
    let board: PathBoard

    var body: some View {
        let step = path.steps[back.to]
        StepLink(step: step, board: board) {
            Text(back.files.isEmpty ? "Retomó «\(step.shortTitle)»"
                 : "Volvió a cambiar \(names), que había dejado en «\(step.shortTitle)»")
                .foregroundStyle(Theme.warning)
        }
        .help(back.files.joined(separator: "\n"))
    }

    private var names: String {
        let names = back.files.prefix(2).map { ($0 as NSString).lastPathComponent }
        return names.joined(separator: back.files.count > 2 ? ", " : " y ") + (back.files.count > 2 ? " y \(back.files.count - 2) más" : "")
    }
}

/// Un texto que lleva a un paso.
private struct StepLink<Label: View>: View {
    let step: PathStep
    let board: PathBoard
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button { board.selected = step.id } label: {
            label().font(.callout).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Ver «\(step.shortTitle)»")
    }
}

private struct MoreButton: View {
    private let title: String
    private let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action).buttonStyle(.plain).font(.callout).foregroundStyle(Theme.secondary)
            .frame(minHeight: 22).contentShape(Rectangle())
    }
}

/// Los archivos que se tocaron, cada uno con sus líneas plegadas.
private struct FileList: View {

    // MARK: - Propiedades

    let files: [StepFile]
    /// Cómo quedaron al final de la sesión, para decir los que volvieron a como estaban.
    let outcome: [StepFile]?

    var body: some View {
        let own = files.filter { !$0.isTemporary }, temporary = files.filter(\.isTemporary)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(own) { row($0) }
            if !temporary.isEmpty {
                Text(own.isEmpty ? "Sólo archivos temporales" : "Temporales").font(.subheadline).foregroundStyle(Theme.muted)
                    .padding(.top, own.isEmpty ? 0 : 4)
                    .help("El agente los escribió fuera del proyecto, para probar o comparar")
                ForEach(temporary) { row($0) }
            }
        }
    }

    // MARK: - Métodos privados

    private func row(_ file: StepFile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let diff = file.shownDiff {
                FileDiff(file: diff, startsOpen: false)
            } else {
                HStack(spacing: 7) {
                    Text(file.isTemporary ? file.name : file.path).font(.callout.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 6)
                    if file.isNew { Text("nuevo").font(.callout).foregroundStyle(Theme.secondary) }
                }
                .padding(.leading, 16).frame(minHeight: 24).help(file.path)
            }
            Text(caption(file)).font(.subheadline).foregroundStyle(Theme.muted).padding(.leading, 16)
        }
    }

    private func caption(_ file: StepFile) -> String {
        var parts = [file.edits == 1 ? "1 edición" : "\(file.edits) ediciones"]
        if file.isDeleted { parts.append("lo borró") }
        if let diff = file.diff, diff.lines.isEmpty, !file.isDeleted {
            parts.append("quedó como estaba")
        } else if outcome?.first(where: { $0.path == file.path })?.diff?.lines.isEmpty == true, !file.isTemporary {
            parts.append("al final de la sesión quedó como estaba")
        } else if file.diff == nil {
            parts.append("sin guardar qué líneas")
        }
        return parts.joined(separator: " · ")
    }
}

private struct FailureRow: View {
    let failure: StepFailure

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.danger).frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(failure.what ?? failure.reason ?? "").font(.callout).foregroundStyle(Theme.text)
                if let below { Text(below).font(.subheadline).foregroundStyle(Theme.muted) }
                if failure.isFixed { Text("Después salió bien").font(.subheadline).foregroundStyle(Theme.alfalfaLight) }
            }
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if failure.count > 1 { Text("\(failure.count) veces").font(.callout).foregroundStyle(Theme.muted).fixedSize() }
        }
        .accessibilityElement(children: .combine)
    }

    /// El motivo y el código de salida, si dice algo más que «falló».
    private var below: String? {
        let code = failure.exitCode.flatMap { $0 == 1 && failure.reason != nil ? nil : "código \($0)" }
        let parts = [failure.what == nil ? nil : failure.reason, code].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Una orden: si salió bien, qué hacía, la orden tal cual y lo que tardó; al pulsarla, su salida.
private struct CommandRow: View {

    // MARK: - Propiedades

    let call: ToolCall

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeOut(duration: 0.12)) { isOpen.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    mark.frame(width: 12)
                    // La descripción la escribe el modelo: la orden va siempre debajo, para que no se esconda tras una frase.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call.description).font(.callout).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                            .lineLimit(isOpen ? nil : 3)
                        if let command = call.command, !isOpen { CommandText(command: command) }
                    }
                    Spacer(minLength: 6)
                    if let seconds = call.duration, seconds >= 1 {
                        Text(PathStep.roughly(seconds)).font(.callout).monospacedDigit().foregroundStyle(Theme.muted).fixedSize()
                    }
                }
                .padding(.vertical, 3).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(call.command.map { "$ " + $0 } ?? call.description)
            .accessibilityLabel([call.description, state].joined(separator: ", "))
            if isOpen { ToolCallDetail(call: call).padding(.leading, 21).padding(.bottom, 6) }
        }
    }

    // MARK: - Propiedades privadas

    @State private var isOpen = false

    private var isRunning: Bool { !call.finished || call.process?.isAlive == true }
    private var state: String { isRunning ? "en marcha" : call.interrupted ? "interrumpida" : call.failed ? "falló" : "salió bien" }

    @ViewBuilder private var mark: some View {
        if isRunning {
            Circle().strokeBorder(Theme.alfalfa, lineWidth: 2).frame(width: 9, height: 9).help("Sigue en marcha")
        } else {
            Image(systemName: call.failed || call.interrupted ? "xmark" : "checkmark").font(.system(size: 10, weight: .bold))
                .foregroundStyle(call.interrupted ? Theme.warning : call.failed ? Theme.danger : Theme.done)
        }
    }
}

/// Una imagen que miró o creó, pequeña y con lo que hizo con ella; al pulsarla, en grande.
private struct ImageRow: View {

    // MARK: - Propiedades

    let image: StepImage
    /// Dónde está; nil si ya no está.
    let url: URL?
    /// Las del paso, para pasar de una a otra en grande.
    let all: [URL]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let url {
                Button { MediaPreview.shared.show(all, selecting: url) } label: { picture }
                    .buttonStyle(.plain).help("Abrir en grande").accessibilityLabel("Abrir \(image.name) en grande")
                    .task(id: url) { loaded = MediaLoader.cached(url) }
                    .task(id: url) { if let image = await MediaLoader.load(url) { loaded = image } }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(image.name).font(.callout.weight(.medium)).foregroundStyle(Theme.text).lineLimit(2).truncationMode(.middle)
                Text(caption).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .help(image.path)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Propiedades privadas

    @State private var loaded: LoadedImage?

    @ViewBuilder private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        Group {
            if let loaded {
                Image(nsImage: loaded.image).resizable().interpolation(.high)
                    .aspectRatio(loaded.size.width / max(1, loaded.size.height), contentMode: .fit)
            } else {
                Theme.field
            }
        }
        .frame(width: 120).frame(minHeight: loaded == nil ? 68 : nil, maxHeight: 130)
        .clipShape(shape).overlay(shape.strokeBorder(Theme.cardBorder)).contentShape(shape)
    }

    private var caption: String {
        var parts: [String] = []
        if image.isCreated { parts.append("La creó") }
        if image.looks > 0 { parts.append(image.looks == 1 ? "La miró 1 vez" : "La miró \(image.looks) veces") }
        if image.unanswered > 0 { parts.append("\(image.unanswered) sin respuesta") }
        if url == nil { parts.append("ya no está") }
        // Al lado de la imagen no caben en una línea.
        return parts.joined(separator: url == nil ? " · " : "\n")
    }
}

private struct TimeTotal: View {
    let seconds: Double
    var body: some View {
        Text(PathStep.roughly(seconds)).font(.callout).monospacedDigit().foregroundStyle(Theme.muted)
    }
}

/// En qué se fue el tiempo: una barra por partes y lo que duró cada una.
private struct TimeShares: View {

    // MARK: - Propiedades

    let shares: [StepShare]
    let waited: Double

    var body: some View {
        let total = max(1, shares.reduce(0) { $0 + $1.seconds })
        VStack(alignment: .leading, spacing: 11) {
            GeometryReader { area in
                let room = max(0, area.size.width - 4 * CGFloat(shares.count))
                HStack(spacing: 2) {
                    ForEach(shares) { share in
                        Rectangle().fill(Self.color(share.kind)).frame(width: 2 + room * share.seconds / total)
                    }
                }
            }
            .frame(height: 8).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
            VStack(spacing: 5) {
                ForEach(shares) { share in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(Self.color(share.kind)).frame(width: 8, height: 8)
                        Text(share.kind.rawValue).foregroundStyle(Theme.secondary)
                        Spacer()
                        Text(PathStep.roughly(share.seconds)).monospacedDigit().foregroundStyle(Theme.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.callout)
            if waited >= 1 {
                Text("Además esperó tu permiso \(PathStep.roughly(waited)).").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: - Métodos privados

    private static func color(_ kind: StepShare.Kind) -> Color {
        switch kind {
        case .thinking: return Color(hex: 0x5B8DEF)
        case .commands: return Color(hex: 0x3FB39A)
        case .waiting: return Color(hex: 0xD9A53B)
        case .images: return Color(hex: 0xB07CE0)
        case .web: return Color(hex: 0xE07A3F)
        case .agents: return Color(hex: 0xD86C9A)
        case .files: return Color(hex: 0x8FA3B8)
        }
    }
}
