import AlfalfaKit
import SwiftUI

/// El script de la tarjeta de permiso: huella, si cambió y su contenido (o las diferencias).
struct PermissionScript: View {
    let script: ScriptDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(script.summary).font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(script.changed || script.error != nil ? Theme.warning : Theme.secondary)
                .help(script.path + (script.sha256.map { "\nSHA-256 " + $0 } ?? ""))
            if script.diff != nil || !script.text.isEmpty { DiffBlock(diff: script.diff ?? script.text) }
            if script.truncated {
                Text("El script es más largo: aquí va sólo el principio.").font(.system(size: 12)).foregroundStyle(Theme.warning)
            }
            if let note = script.note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted) }
        }
        .textSelection(.enabled)
    }
}

/// «Negar con motivo»: lo que escribas le llega al agente, que distingue «no» de «sí, si cambias esto».
struct PermissionDenial: View {
    let request: PermissionRequest
    @ObservedObject var session: LiveSession
    @State private var open = false
    @State private var kind = DenialKind.change
    @State private var note = ""

    var body: some View {
        Button("Negar con motivo…") { open = true }
            .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
            .disabled(session.answered.contains(request.id))
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Respuesta", selection: $kind) {
                        ForEach(DenialKind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    TextField("Por ejemplo: vuelve a pedirlo con 900 segundos", text: $note, axis: .vertical)
                        .lineLimit(2...5).frame(width: 340).newlineOnShiftReturn()
                    Button("Enviar") {
                        session.deny(request.id, kind: kind, note: clean)
                        open = false
                    }
                    .disabled(kind == .change && clean.isEmpty)
                }
                .padding(14)
            }
    }

    private var clean: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Lo concedido en este encargo, con su botón para quitarlo.
struct JobPermissionsList: View {
    let permissions: [JobPermission]
    let onRemove: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Permisos de este encargo").font(.system(size: 12.5, weight: .semibold))
            ForEach(permissions) { permission in
                HStack(spacing: 6) {
                    Text(permission.text).lineLimit(1).truncationMode(.middle).help(permission.text)
                    Spacer(minLength: 4)
                    Button { onRemove(permission.id) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).help("Quitarlo: se volverá a preguntar")
                        .accessibilityLabel("Quitar el permiso \(permission.text)")
                }
                .font(.system(size: 12))
            }
        }
        .foregroundStyle(Theme.secondary)
    }
}
