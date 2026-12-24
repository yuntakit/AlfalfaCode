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
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                GeometryReader { area in
                    welcome(NewTaskMetrics(area: area.size, firstRun: model.firstRun != nil), height: area.size.height)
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
            Divider().overlay(Theme.border)
            SidePanel(folder: model.folder, snapshot: model.newSnapshot, ollama: model.newOllama, timeline: nil,
                      providerID: model.modelIndex.provider(of: model.model),
                      providerName: model.currentProviderName)
                .frame(width: Theme.panelWidth)
        }
        .sheet(isPresented: $brainstorming) {
            BrainstormSheet(model: model.model, effort: model.effort, start: model.startBrainstorm)
        }
        .onChange(of: shouldShowBrowserFirstRun, initial: true) { _, show in
            if show { showingBrowserFirstRun = true }
        }
        .sheet(isPresented: $showingBrowserFirstRun, onDismiss: { browserFirstRunSeen = true }, content: {
            BrowserFirstRunCard().environmentObject(model)
        })
    }

    private var shouldShowBrowserFirstRun: Bool {
        model.firstRunGuideChecked && !browserFirstRunSeen && model.firstRun == nil && model.launcher != nil
            && model.providers.contains(where: \.configured) && model.connecting == nil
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
                    Image(systemName: "plus").font(.system(size: 16)).foregroundStyle(Theme.text)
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
        .frame(maxWidth: 800)
        .padding(.horizontal, 16).padding(.bottom, 24)
    }

    /// Lo que no cabe en una línea baja entero a otra.
    private var options: some View {
        WrappingRow(spacing: 2, maxSpacing: 34, lineSpacing: 6) {
            Label(model.folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Sin carpeta",
                  systemImage: "folder")
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 5).frame(maxWidth: 200).frame(height: 28)
                .help(model.folder ?? "")
            modelMenu
            effortMenu
            ModeMenu(mode: model.mode, help: "Permisos o Lluvia de ideas",
                     brainstorm: { brainstorming = true },
                     canBrainstorm: model.folder != nil && model.launcher != nil
                        && !model.model.isEmpty && model.firstRun == nil) { model.mode = $0 }
            Toggle(isOn: $model.readOnly) { Text("Solo lectura") }.toggleStyle(ReadOnlyToggleStyle())
        }
    }

    /// Con un modelo que se sabe que no ve imágenes no se adjuntan; si no se sabe, sí.
    private var allowsImages: Bool { model.allowsImages(model.model) }

    /// Empezar; con imágenes que el modelo elegido no ve, antes se pregunta qué hacer.
    private func start() {
        guard canStart else { return }
        if model.draftImages.contains(where: Attachments.isImage), !allowsImages {
            askingAboutImages = true
            return
        }
        model.startTask()
    }

    private var canStart: Bool {
        model.launcher != nil && model.folder != nil
            && (model.draftHasText || !model.draftImages.isEmpty)
    }

    private var modelMenu: some View {
        Menu {
            ModelMenuItems(app: model, groups: model.modelGroups, selected: model.model) { name in
                model.choose(name) { model.model = $0 }
            }
            Divider()
            Button("Proveedores…") { openProviders() }
        } label: {
            TrayLabel(text: model.label(for: model.model), filled: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Modelo")
        .accessibilityValue(model.label(for: model.model))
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
            Text("Nuevo encargo").font(metrics.headerFont)
                .frame(maxWidth: .infinity, minHeight: metrics.headerHeight, maxHeight: metrics.headerHeight,
                       alignment: metrics.compact ? .center : .bottom)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                // Un hueco arriba y tres abajo: el conjunto queda algo por encima del centro.
                VStack(spacing: 0) {
                    Spacer(minLength: 12)
                    question(metrics)
                    folders(metrics)
                    shortcuts(metrics)
                    resumeList
                    Spacer(minLength: 12)
                    Spacer(minLength: 0)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: max(0, height - metrics.headerHeight))
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func question(_ metrics: NewTaskMetrics) -> some View {
        VStack(spacing: metrics.compact ? 6 : 10) {
            LeafBadge(size: metrics.leaf)
            Text("¿Qué quieres encargar?").font(metrics.questionFont).accessibilityAddTraits(.isHeader)
            Text("Elige un espacio de trabajo, describe la tarea y yo me encargo del resto.")
                .font(metrics.hintFont).foregroundStyle(Theme.secondary)
            if let firstRun = model.firstRun {
                FirstRunCard(firstRun: firstRun, openProviders: openProviders).padding(.top, 12)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, metrics.compact ? 18 : 40)
    }

    private func folders(_ metrics: NewTaskMetrics) -> some View {
        VStack(spacing: metrics.compact ? 6 : 18) {
            WrappingRow(alignment: .center, spacing: metrics.cardGap) {
                ForEach(model.folderChoices, id: \.self) { path in
                    FolderCard(path: path, selected: model.folder == path, metrics: metrics) {
                        model.select(folder: path)
                    }
                }
            }
            Button { model.chooseFolder() } label: {
                HStack(spacing: 8) {
                    Text("Abrir otra carpeta").font(metrics.buttonFont.weight(.medium))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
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
        WrappingRow(alignment: .center, spacing: metrics.compact ? 12 : 24, lineSpacing: 10) {
            // Como /import de Codex, pero desde la app de Ollama: trae un chat como contexto.
            NewTaskButton(title: "Cargar chat de Ollama", symbol: "square.and.arrow.down", metrics: metrics) {
                importingOllama = true
            }
            .disabled(model.folder == nil)
            .help(model.folder == nil ? "Elige antes una carpeta"
                  : "Continúa aquí una conversación de la app de Ollama")
            .sheet(isPresented: $importingOllama) { OllamaImportView().environmentObject(model) }
            NewTaskButton(title: "Cola de encargos", symbol: "list.number", metrics: metrics) { planningQueue = true }
                .disabled(model.folder == nil || model.launcher == nil || model.firstRun != nil)
                .sheet(isPresented: $planningQueue) {
                    TaskQueueEditor(folder: model.folder ?? "") { tasks, mode, parallelism in
                        model.startQueue(tasks: tasks, mode: mode, parallelism: parallelism)
                    }
                }
        }
        .padding(.top, metrics.compact ? 6 : 14).padding(.bottom, 12)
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
            .textFieldStyle(.plain).font(.system(size: 16)).lineLimit(1...5).focused(focused)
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
    }
}
