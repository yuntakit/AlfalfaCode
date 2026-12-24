import AlfalfaKit
import SwiftUI

/// Selector de modo de permisos, como el de Claude Code: Auto, Manual, Aceptar
/// ediciones, Plan y Turbo, y aparte «Omitir permisos», que se confirma antes de activarse.
struct ModeMenu: View {
    let mode: String
    var help = "Modo de permisos"
    var brainstorm: (() -> Void)?
    var canBrainstorm = true
    let choose: (String) -> Void

    @State private var open = false
    @State private var confirming = false

    private var current: PermissionMode { PermissionMode.named(mode) }

    var body: some View {
        Button { open.toggle() } label: {
            TrayLabel(text: current == .turbo ? "Turbo activo" : current.title, symbol: current.symbol,
                      filled: current != .auto, color: current == .omitir ? Theme.danger : Theme.text)
        }
        .buttonStyle(.plain).help(help).accessibilityLabel("Modo: " + current.title)
        .popover(isPresented: $open, arrowEdge: .top) { panel }
        .alert("¿Omitir permisos?", isPresented: $confirming) {
            Button("Habilitar", role: .destructive) { choose(PermissionMode.omitir.rawValue) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("El agente ejecutará cualquier orden sin preguntarte, también fuera del sandbox, con todos los permisos de tu usuario y con red. Sólo las reglas prohibidas lo frenan.")
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let brainstorm {
                Button {
                    open = false
                    brainstorm()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .foregroundStyle(canBrainstorm ? Theme.alfalfaLight : Theme.muted)
                        Text("Lluvia de ideas…").fontWeight(.medium)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 34)
                    .foregroundStyle(canBrainstorm ? Theme.text : Theme.muted)
                    // En gris: el verde de fondo es del modo elegido.
                    .background(canBrainstorm ? Theme.control : .clear, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canBrainstorm)
                Divider().overlay(Theme.border).padding(.top, 6)
            }
            Text("Permisos").font(.callout).foregroundStyle(Theme.muted)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
            ForEach(Array([PermissionMode.auto, .manual, .ediciones, .plan, .turbo].enumerated()), id: \.element) { index, option in
                Button { pick(option) } label: { row(option, number: index + 1) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
            }
            Divider().overlay(Theme.border).padding(.vertical, 4)
            Button { pick(.omitir) } label: {
                HStack {
                    Text(PermissionMode.omitir.title)
                        .foregroundStyle(current == .omitir ? Theme.danger : Theme.text)
                    Spacer()
                    Text(current == .omitir ? "Activo" : "Habilitar").font(.callout)
                        .foregroundStyle(current == .omitir ? Theme.danger : Theme.secondary)
                }
                .padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
        .frame(width: brainstorm == nil ? 330 : 270)
        .background(Theme.card)
    }

    private func row(_ option: PermissionMode, number: Int) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(option.title).foregroundStyle(Theme.text)
                if brainstorm == nil {
                    Text(option.summary).font(.callout).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if option == current {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.alfalfaLight)
            }
            if brainstorm == nil {
                Text("\(number)").font(.callout).foregroundStyle(Theme.muted).monospacedDigit()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(option == current ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .help(option.summary)
    }

    private func pick(_ option: PermissionMode) {
        open = false
        if option.needsConfirmation && current != option {
            confirming = true
        } else {
            choose(option.rawValue)
        }
    }
}
