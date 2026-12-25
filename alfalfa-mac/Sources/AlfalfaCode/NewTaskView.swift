import AlfalfaKit
import SwiftUI

/// Pantalla «Nuevo encargo».
struct NewTaskView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Bool
    @State private var importingOllama = false
    @State private var planningQueue = false
    @State private var brainstorming = false
    @State private var showingBrowserFirstRun = false
    @AppStorage(Preferences.Key.browserFirstRunSeen) private var browserFirstRunSeen = false
    /// Al empezar con imágenes que el modelo no ve: cambiar de modelo o quitarlas.
    @State private var askingAboutImages = false
    /// Al empezar sin un modelo que valga: la hoja para elegirlo y, si se eligió, seguir donde estaba.
    @State private var choosingModel = false
    @State private var startsAfterChoosing = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ConversationWithPane {
            VStack(spacing: 0) {
                GeometryReader { area in
                    welcome(NewTaskMetrics(area: area.size, firstRun: model.mustChooseModel),
                            height: area.size.height)
                }
                if let error = model.loadError {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.warning).padding(.bottom, 8)
                }
                composer
            }
            // Cada vez que se abre, la rama y los cambios de la carpeta de ahora: sin esto el
            // panel enseñaba los del arranque de la app (una rama que ya no existía).
            .task { await model.refreshNewPanel() }
            .frame(maxWidth: .infinity)
            // A la altura del de la cabecera de una sesión.
            .overlay(alignment: .topTrailing) {
                DetailsButton().inTitleBar().padding(.top, 15).padding(.trailing, 24)
            }
            DetailsPane {
                SidePanel(folder: model.folder, snapshot: model.newSnapshot, ollama: model.newOllama, timeline: nil,
                          providerID: model.hasNoModel ? nil : model.modelIndex.provider(of: model.model),
                          providerName: model.currentProviderName)
            }
        }
        .sheet(isPresented: $brainstorming) {
            BrainstormSheet(model: model.model, effort: model.effort, start: model.startBrainstorm)
        }
        .sheet(isPresented: $choosingModel, onDismiss: continueAfterChoosing) {
            StartSheet(openProviders: openProviders) { startsAfterChoosing = true }
        }
        .onChange(of: shouldShowBrowserFirstRun, initial: true) { _, show in
            if show { showingBrowserFirstRun = true }
        }
        .sheet(isPresented: $showingBrowserFirstRun, onDismiss: { browserFirstRunSeen = true }, content: {
            BrowserFirstRunCard().environmentObject(model)
        })
    }

    /// Después del primer encargo: el navegador ya viene elegido, y antes sólo sería una pregunta más.
    private var shouldShowBrowserFirstRun: Bool {
        model.firstRunGuideChecked && !browserFirstRunSeen && !model.needsModel && model.launcher != nil
            && !model.summaries.isEmpty && model.providers.contains(where: \.configured) && model.connecting == nil
    }

    private var resumeList: some View {
        VStack(spacing: 4) {
            ForEach(model.resumable) { summary in
                Button { model.resume(summary) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise").foregroundStyle(Theme.warning)
                        Text("Reanudar «\(summary.task ?? summary.id)»").lineLimit(1)
                    }
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 12).frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Sesión interrumpida: continúa desde \(summary.cwd ?? "")")
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 10) {
            AttachmentStrip(images: $model.draftImages, blocked: !allowsImages)
                .frame(maxWidth: .infinity, alignment: .leading)
            ImageNoticeLine(notice: model.newImageNotice)
            ComposerFrame {
                Button { ImagePicker.choose(into: &model.draftImages, withImages: allowsImages) } label: {
                    Image(systemName: "plus").font(.system(size: 15)).foregroundStyle(Theme.text)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ImageSupport.attachHelp(allowsImages: allowsImages))
                .accessibilityLabel(allowsImages ? "Adjuntar imágenes o archivos" : "Adjuntar archivos")
                NewTaskTextField(draft: model.newDraft, focused: $focused, onSubmit: start) { old, new in
                    model.noteDraft(new)
                    guard let dropped = DroppedImages.extract(old: old, new: new) else { return }
                    model.draft = dropped.text
                    if !allowsImages, dropped.images.contains(where: Attachments.isImage) {
                        model.newImageNotice.show()
                    }
                    ImagePicker.add(dropped.images, to: &model.draftImages, withImages: allowsImages)
                }
                Button(action: start) { SendCircle(ready: canStart) }
                    .buttonStyle(.plain).disabled(!canStart).accessibilityLabel("Empezar")
                    .help(model.folder == nil ? "Elige la carpeta y empieza" : "Empezar")
            } options: {
                options
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                ImagePicker.drop(providers, into: $model.draftImages, withImages: allowsImages) {
                    model.newImageNotice.show()
                }
            }
            .confirmationDialog(ImageChoiceButtons.title, isPresented: $askingAboutImages) {
                ImageChoiceButtons(alternatives: model.imageAlternatives(to: model.model)) { choice in
                    model.model = choice.model
                    model.startTask()
                } dropImages: {
                    model.draftImages.removeAll(where: Attachments.isImage)
                    model.startTask()
                }
            } message: {
                Text(ImageChoiceButtons.message(model: model.label(for: model.model),
                                                alternatives: model.imageAlternatives(to: model.model)))
            }
        }
        .frame(maxWidth: Theme.column)
        .padding(.horizontal, 16).padding(.bottom, 24)
    }

    /// Lo que no cabe en una línea baja entero a otra.
    private var options: some View {
        WrappingRow(spacing: 2, maxSpacing: .infinity, lineSpacing: 4) {
            folderMenu
            modelMenu
            effortMenu
            ModeMenu(mode: model.mode, help: "Permisos o Lluvia de ideas",
                     brainstorm: { brainstorming = true },
                     canBrainstorm: model.folder != nil && model.launcher != nil
                        && !model.model.isEmpty && !model.needsModel) { model.mode = $0 }
            Toggle(isOn: $model.readOnly) { Text("Solo lectura") }.toggleStyle(ReadOnlyToggleStyle())
        }
    }

    /// Con un modelo que se sabe que no ve imágenes no se adjuntan; si no se sabe, sí.
    private var allowsImages: Bool { model.allowsImages(model.model) }

    /// Empezar. Lo que falte (la carpeta, el modelo) se pide aquí y se sigue: lo escrito no se pierde. Con imágenes
    /// que el modelo elegido no ve, antes se pregunta qué hacer.
    private func start() {
        guard canStart else { return }
        if model.folder == nil { model.chooseFolder() }
        guard model.folder != nil else { return }
        guard !model.mustChooseModel else {
            choosingModel = true
            return
        }
        if model.draftImages.contains(where: Attachments.isImage), !allowsImages {
            askingAboutImages = true
            return
        }
        model.startTask()
    }

    private var canStart: Bool { model.launcher != nil && (model.draftHasText || !model.draftImages.isEmpty) }

    /// Las mismas carpetas de las tarjetas, a mano también cuando se está escribiendo.
    private var folderMenu: some View {
        let name = model.folder.map(FolderCard.name) ?? "Elige una carpeta"
        return Menu {
            ForEach(model.folderChoices, id: \.self) { path in
                Button { model.select(folder: path) } label: {
                    if path == model.folder {
                        Label(FolderCard.name(path), systemImage: "checkmark")
                    } else {
                        Text(FolderCard.name(path))
                    }
                }
            }
            Divider()
            Button("Abrir otra carpeta…") { model.chooseFolder() }
        } label: {
            TrayLabel(text: name, symbol: "folder")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(maxWidth: 200)
        .accessibilityLabel("Carpeta").accessibilityValue(name)
        .help(model.folder ?? "Elige una carpeta")
    }

    private var modelMenu: some View {
        Menu {
            ModelMenuItems(app: model, groups: model.modelGroups, selected: model.model) { name in
                // El primero que se elige queda también para los siguientes.
                let isFirst = model.needsModel
                model.choose(name) { if isFirst { model.begin(with: $0) } else { model.model = $0 } }
            }
            Divider()
            Button("Proveedores…") { openProviders() }
        } label: {
            TrayLabel(text: model.modelLabel, filled: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Modelo")
        .accessibilityValue(model.modelLabel)
    }

    private var effortMenu: some View {
        Menu {
            ForEach(Presentation.efforts, id: \.value) { effort in
                Button { model.effort = effort.value } label: {
                    if effort.value == model.effort { Label(effort.label, systemImage: "checkmark") } else { Text(effort.label) }
                }
            }
        } label: {
            TrayLabel(text: Presentation.effortLabel(model.effort))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Esfuerzo")
        .accessibilityValue(Presentation.effortLabel(model.effort))
    }
}

// MARK: - Métodos privados

extension NewTaskView {
    /// El título y, debajo, qué encargar. En una ventana baja se desplaza en vez de recortarse.
    private func welcome(_ metrics: NewTaskMetrics, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            NewTaskHeader(height: metrics.headerHeight)
            ScrollView {
                // Un hueco arriba y tres abajo: el conjunto queda algo por encima del centro.
                VStack(spacing: 0) {
                    Spacer(minLength: 12)
                    question(metrics)
                    folders(metrics)
                    Divider().overlay(Theme.border).frame(maxWidth: 600)
                        .padding(.top, metrics.compact ? 6 : 10).padding(.bottom, metrics.compact ? 12 : 18)
                    shortcuts(metrics)
                    resumeList
                    Spacer(minLength: 12)
                    Spacer(minLength: 0)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: max(0, height - metrics.headerHeight))
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func question(_ metrics: NewTaskMetrics) -> some View {
        VStack(spacing: metrics.compact ? 6 : 8) {
            LeafBadge(size: metrics.leaf).padding(.bottom, metrics.compact ? 2 : 8)
            (Text("¿Qué quieres ") + Text("encargar?").foregroundColor(Theme.alfalfa))
                .font(metrics.questionFont.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("Elige un espacio de trabajo, describe la tarea y yo me encargo del resto.")
                .foregroundStyle(Theme.secondary)
            if model.mustChooseModel { FirstRunCard(openProviders: openProviders).padding(.top, 12) }
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, metrics.compact ? 18 : 28)
    }

    private func folders(_ metrics: NewTaskMetrics) -> some View {
        VStack(spacing: metrics.compact ? 4 : 10) {
            WrappingRow(alignment: .center, spacing: 10) {
                ForEach(model.folderChoices, id: \.self) { path in
                    FolderCard(path: path, selected: model.folder == path, height: metrics.controlHeight) {
                        model.select(folder: path)
                    }
                }
            }
            Button { model.chooseFolder() } label: {
                HStack(spacing: 7) {
                    Text(model.folderChoices.isEmpty ? "Elegir carpeta" : "Abrir otra carpeta")
                        .font(.body.weight(.medium))
                    Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(Theme.alfalfaLight)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Carpeta")
    }

    private func shortcuts(_ metrics: NewTaskMetrics) -> some View {
        WrappingRow(alignment: .center, spacing: metrics.compact ? 12 : 18, lineSpacing: 10) {
            // Como /import de Codex, pero desde la app de Ollama: trae un chat como contexto.
            NewTaskButton(title: "Cargar chat de Ollama", metrics: metrics) { importingOllama = true } icon: {
                RobotIcon()
            }
            .disabled(model.folder == nil)
            .help(model.folder == nil ? "Elige antes una carpeta"
                  : "Continúa aquí una conversación de la app de Ollama")
            .sheet(isPresented: $importingOllama) { OllamaImportView().environmentObject(model) }
            NewTaskButton(title: "Cola de encargos", metrics: metrics) { planningQueue = true } icon: {
                Image(systemName: "list.number").font(.system(size: 14))
            }
                .disabled(model.folder == nil || model.launcher == nil || model.needsModel)
                .sheet(isPresented: $planningQueue) {
                    TaskQueueEditor(folder: model.folder ?? "") { tasks, mode, parallelism in
                        model.startQueue(tasks: tasks, mode: mode, parallelism: parallelism)
                    }
                }
        }
        .padding(.bottom, 12)
    }

    private func continueAfterChoosing() {
        guard startsAfterChoosing else { return }
        startsAfterChoosing = false
        start()
    }

    /// «Proveedores…» abre la misma parte de la ventana de Ajustes.
    private func openProviders() {
        UserDefaults.standard.set(SettingsSection.proveedores.rawValue, forKey: Preferences.Key.section)
        openSettings()
    }
}

/// El cuadro de Nuevo encargo. Observa sólo el texto (`DraftText`): escribir no redibuja el resto.
private struct NewTaskTextField: View {
    @ObservedObject var draft: DraftText
    @EnvironmentObject private var model: AppModel
    var focused: FocusState<Bool>.Binding
    @State private var focusID = UUID()
    let onSubmit: () -> Void
    let onChange: (String, String) -> Void

    var body: some View {
        TextField("Describe una tarea o haz una pregunta", text: $draft.text,
                  prompt: Text("Describe una tarea o haz una pregunta").foregroundStyle(Theme.muted), axis: .vertical)
            .textFieldStyle(.plain).font(Theme.composerFont).lineLimit(1...5).focused(focused)
            // Con el foco aquí, un texto largo pegado se adjunta (PasteGuard) en vez de entrar en el cuadro.
            .onChange(of: focused.wrappedValue) { _, now in model.composer(focusID, focused: now) }
            .onDisappear { model.composer(focusID, focused: false) }
            // Última red (PasteGuard ya lo para antes): un texto largo que aun así entró sale del cuadro.
            .onChange(of: draft.text) { old, new in
                guard let long = PastedText.extract(old: old, new: new), model.attachPasted(text: long.pasted)
                else { return }
                draft.text = long.text
            }
            .accessibilityLabel("Encargo")
            .onChange(of: draft.text) { old, new in onChange(old, new) }
            .onSubmit(onSubmit)
            .newlineOnShiftReturn()
            .focusedOnOpen(focused, calls: model.composerCalls)
    }
}
