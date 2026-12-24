import SwiftUI

/// Las medidas de «Nuevo encargo». Con sitio son las de la maqueta; en la ventana con la que se abre la app encogen lo
/// justo para que las cinco carpetas quepan en una fila, y en una estrecha o baja se recogen más. También la primera
/// vez, para que la tarjeta «Empieza gratis» se vea entera.
struct NewTaskMetrics {

    // MARK: - Tipos

    private enum Fit { case wide, medium, compact }

    // MARK: - Propiedades

    var compact: Bool { fit == .compact }

    var headerFont: Font { .system(size: pick(30, 28, 20)) }
    var headerHeight: CGFloat { pick(84, 76, 52) }
    var leaf: CGFloat { pick(92, 84, 60) }
    var questionFont: Font { .system(size: pick(42, 38, 28)) }
    var hintFont: Font { .system(size: pick(17, 16, 14.5)) }
    var cardFont: Font { .system(size: pick(18, 16.5, 15)) }
    var cardHeight: CGFloat { pick(94, 90, 74) }
    var cardWidth: ClosedRange<CGFloat> { pick(120, 104, 100)...210 }
    var cardPadding: CGFloat { pick(20, 16, 14) }
    var cardGap: CGFloat { pick(17, 12, 10) }
    var buttonWidth: CGFloat { pick(290, 270, 205) }
    var buttonFont: Font { .system(size: pick(15.5, 15.5, 14)) }

    // MARK: - Propiedades privadas

    private let fit: Fit

    // MARK: - Inicializadores

    init(area: CGSize, firstRun: Bool) {
        if firstRun || area.width < 600 || area.height < 620 {
            fit = .compact
        } else {
            fit = area.width < 760 ? .medium : .wide
        }
    }

    // MARK: - Métodos privados

    private func pick(_ wide: CGFloat, _ medium: CGFloat, _ compact: CGFloat) -> CGFloat {
        switch fit {
        case .wide: return wide
        case .medium: return medium
        case .compact: return compact
        }
    }
}

/// Una carpeta de trabajo. La elegida lleva borde verde y su marca, que se ve también sin distinguir el color.
struct FolderCard: View {

    // MARK: - Propiedades

    let path: String
    let selected: Bool
    let metrics: NewTaskMetrics
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "folder").font(.system(size: metrics.compact ? 17 : 20))
                        .foregroundStyle(selected ? Theme.alfalfa : Theme.text)
                    Spacer(minLength: 0)
                    if selected { mark }
                }
                Spacer(minLength: 4)
                Text(name).font(metrics.cardFont).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, metrics.cardPadding).padding(.vertical, metrics.compact ? 12 : 17)
            .frame(minWidth: metrics.cardWidth.lowerBound, maxWidth: metrics.cardWidth.upperBound)
            .frame(height: metrics.cardHeight)
            .background(selected ? Theme.alfalfaTint : Theme.card, in: shape)
            .overlay(shape.strokeBorder(selected ? Theme.alfalfa : Theme.cardBorder, lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(path)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Propiedades privadas

    private var name: String { URL(fileURLWithPath: path).lastPathComponent }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 13) }

    private var mark: some View {
        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dark)
            .frame(width: 21, height: 21).background(Theme.alfalfa, in: Circle())
            // Más cerca de la esquina que el texto, como en la maqueta.
            .padding(.trailing, -metrics.cardPadding / 2).padding(.top, -4)
    }
}

/// Los dos botones grandes de debajo de las carpetas.
struct NewTaskButton: View {

    // MARK: - Propiedades

    let title: String
    let symbol: String
    let metrics: NewTaskMetrics
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.compact ? 9 : 14) {
                Image(systemName: symbol).font(.system(size: metrics.compact ? 14 : 17))
                Text(title).font(metrics.buttonFont).lineLimit(1)
            }
            .foregroundStyle(isEnabled ? Theme.text : Theme.muted)
            .frame(width: metrics.buttonWidth, height: metrics.compact ? 40 : 46)
            .background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(Theme.cardBorder))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Propiedades privadas

    @Environment(\.isEnabled) private var isEnabled

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 11) }
}
