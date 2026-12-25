import SwiftUI

/// Las medidas de «Nuevo encargo». En una ventana baja, y la primera vez para que la tarjeta «¿Quién lo hace?» se vea
/// entera, se recogen los dibujos y los huecos; la letra apenas cambia.
struct NewTaskMetrics {

    // MARK: - Propiedades

    let compact: Bool

    var headerHeight: CGFloat { compact ? 60 : 78 }
    var leaf: CGFloat { compact ? 52 : 68 }
    var questionFont: Font { compact ? .title : .largeTitle }
    var controlHeight: CGFloat { compact ? 36 : 40 }
    var buttonWidth: CGFloat { compact ? 200 : 236 }

    // MARK: - Inicializadores

    init(area: CGSize, firstRun: Bool) {
        compact = firstRun || area.height < 560
    }
}

/// El título de la pantalla, con su raya verde.
struct NewTaskHeader: View {
    let height: CGFloat

    var body: some View {
        VStack(spacing: 9) {
            Text("Nuevo encargo").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Capsule().fill(Theme.alfalfa).frame(width: 48, height: 2.5).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottom)
    }
}

/// Una carpeta de trabajo. La elegida lleva borde verde y su marca, que se ve también sin distinguir el color.
struct FolderCard: View {

    // MARK: - Propiedades

    let path: String
    let selected: Bool
    let height: CGFloat
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 9) {
                Image(systemName: "folder").font(.system(size: 14))
                    .foregroundStyle(selected ? Theme.alfalfa : Theme.text)
                Text(Self.name(path)).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if selected { mark }
            }
            .padding(.leading, 13).padding(.trailing, selected ? 9 : 14)
            .frame(maxWidth: 210).frame(height: height)
            .background(selected ? Theme.alfalfaTint : Theme.card, in: shape)
            .overlay(shape.strokeBorder(selected ? Theme.alfalfa : Theme.cardBorder, lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(path)
        .accessibilityLabel(Self.name(path))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Propiedades privadas

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 11) }

    private var mark: some View {
        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.dark)
            .frame(width: 18, height: 18).background(Theme.alfalfa, in: Circle())
            .padding(.leading, 4)
    }

    // MARK: - Métodos públicos

    /// La carpeta, sin la ruta.
    static func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
}

/// Los dos botones grandes de debajo de las carpetas.
struct NewTaskButton<Icon: View>: View {

    // MARK: - Propiedades

    let title: String
    let metrics: NewTaskMetrics
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                icon
                Text(title).font(.body.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(Theme.text)
            .frame(width: metrics.buttonWidth, height: metrics.controlHeight)
            .background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(Theme.cardBorder))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Propiedades privadas

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 11) }
}

/// El robot de «Cargar chat de Ollama», en la misma rejilla de 24 que la hoja.
struct RobotShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
            Path(roundedRect: CGRect(origin: p(x, y), size: CGSize(width: width * unit, height: height * unit)),
                 cornerRadius: radius * unit)
        }
        var path = box(4, 7.5, 16, 12.5, 3.5)
        path.addPath(box(11, 2.5, 2, 2, 1))
        let antenna = (p(12, 4.5), p(12, 7.5)), mouth = (p(9.4, 16.4), p(14.6, 16.4))
        let ears = [(p(1.8, 12.2), p(1.8, 15.4)), (p(22.2, 12.2), p(22.2, 15.4))]
        let eyes = [(p(8.8, 11.6), p(8.8, 12.8)), (p(15.2, 11.6), p(15.2, 12.8))]
        for (from, to) in ears + eyes + [antenna, mouth] {
            path.move(to: from)
            path.addLine(to: to)
        }
        return path
    }
}

struct RobotIcon: View {
    var size: CGFloat = 18

    var body: some View {
        RobotShape()
            .stroke(Theme.alfalfa, style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
