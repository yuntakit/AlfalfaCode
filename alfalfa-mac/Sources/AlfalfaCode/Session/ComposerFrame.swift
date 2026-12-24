import SwiftUI

/// El cuadro de escribir, el mismo en Nuevo encargo y en una sesión: el texto en su recuadro y, saliendo por debajo, la
/// bandeja con las opciones.
struct ComposerFrame<Field: View, Options: View>: View {

    // MARK: - Propiedades

    @ViewBuilder let field: Field
    @ViewBuilder let options: Options

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) { field }
                .padding(.leading, 15).padding(.trailing, 9).padding(.vertical, 9)
                .background(Theme.composer, in: box)
                .overlay(box.strokeBorder(Theme.cardBorder))
                // Por encima de la bandeja, que empieza detrás de sus esquinas.
                .zIndex(1)
            options
                .font(Theme.trayFont).foregroundStyle(Theme.text)
                .padding(.horizontal, 10).padding(.top, 7 + overlap).padding(.bottom, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.tray, in: trayShape)
                .overlay(trayShape.strokeBorder(Theme.border))
                .padding(.top, -overlap)
        }
    }

    // MARK: - Propiedades privadas

    /// Lo que la bandeja se mete por detrás del cuadro.
    private var overlap: CGFloat { 16 }

    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: 16) }

    private var trayShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
    }
}

/// Lo que se ve de un menú de la bandeja: su texto y la flecha. El modelo, y un modo que no es el normal, van en
/// una cápsula.
struct TrayLabel: View {

    // MARK: - Propiedades

    let text: String
    var symbol: String?
    var filled = false
    var color = Theme.text

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)) }
            Text(text).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold))
        }
        .font(Theme.trayFont).foregroundStyle(color)
        .padding(.horizontal, filled ? 11 : 5).frame(height: 26)
        .background(filled ? Theme.bubble : .clear, in: Capsule())
        .contentShape(Capsule())
    }
}

/// «Solo lectura»: el candado, el texto y un interruptor. El candado y el lado del interruptor lo dicen también sin
/// el color.
struct ReadOnlyToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: configuration.isOn ? "lock.fill" : "lock.open").font(.system(size: 12))
                configuration.label.lineLimit(1)
                Capsule().fill(configuration.isOn ? Theme.alfalfa : Theme.switchOff).frame(width: 30, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? Theme.dark : Theme.light)
                            .frame(width: 13, height: 13).padding(2.5)
                    }
            }
            .font(Theme.trayFont)
            .foregroundStyle(configuration.isOn ? Theme.alfalfaLight : Theme.text)
            .padding(.horizontal, 5).frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Solo lectura")
        .accessibilityValue(configuration.isOn ? "activado" : "desactivado")
        .help("Solo lectura: el agente no puede editar archivos ni ejecutar órdenes")
    }
}

/// El botón redondo de enviar: verde, y apagado mientras no haya nada que mandar.
struct SendCircle: View {
    let ready: Bool

    var body: some View {
        // El avión pesa hacia arriba a la derecha: centrado a la vista queda un punto más abajo.
        Image(systemName: "paperplane").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.dark)
            .offset(x: -1, y: 1)
            .frame(width: 30, height: 30)
            .background(ready ? Theme.alfalfa : Theme.alfalfa.opacity(0.75), in: Circle())
    }
}
