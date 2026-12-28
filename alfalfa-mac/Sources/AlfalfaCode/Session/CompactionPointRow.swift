import AlfalfaKit
import SwiftUI

/// En el panel de contexto: cuándo compacta sola esta sesión, con lo que son esos tokens en su modelo.
struct CompactionPointRow: View {

    // MARK: - Propiedades

    let point: CompactionPoint
    let limit: Int
    let tier: PriceTier?
    var onChange: ((CompactionPoint) -> Void)?

    @State private var typing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Compactar sola").foregroundStyle(Theme.muted)
                Spacer(minLength: 4)
                if let onChange {
                    menu(onChange)
                } else {
                    Text(title(point)).foregroundStyle(Theme.secondary)
                }
            }
            .font(.callout)
            if let tier {
                Text((tier.indicative ? "En la API cobra " : "Cobra ")
                     + "\(tier.multiplier) desde \(CatalogFormat.window(tier.from)).")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Métodos privados

    private func menu(_ onChange: @escaping (CompactionPoint) -> Void) -> some View {
        Menu {
            if tier != nil { option(.saving, onChange) }
            ForEach(options, id: \.self) { option($0, onChange) }
            Divider()
            Button("Otro porcentaje…") { typing = true }
        } label: {
            Text(title(point)).fontWeight(.medium)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(point.explanation)
        .accessibilityLabel("Compactar sola: \(title(point))")
        .popover(isPresented: $typing, arrowEdge: .bottom) {
            CompactionPercentField(percent: point.percentShown) { percent in
                typing = false
                onChange(.percent(percent))
            }
        }
    }

    private func option(_ option: CompactionPoint, _ onChange: @escaping (CompactionPoint) -> Void) -> some View {
        Button { onChange(option) } label: {
            if option == point {
                Label(title(option), systemImage: "checkmark")
            } else {
                Text(title(option))
            }
        }
        .help(option.explanation)
    }

    /// Los del menú y, en su sitio, el que se escribió.
    private var options: [CompactionPoint] { CompactionPoint.options(including: point) }

    private func title(_ point: CompactionPoint) -> String {
        "\(point.label) · \(CatalogFormat.window(point.tokens(limit: limit, tier: tier)))"
    }
}

/// «Otro porcentaje…»: un número entre los que admite el motor.
struct CompactionPercentField: View {

    // MARK: - Propiedades

    let use: (Int) -> Void

    @State private var text: String
    @FocusState private var focused: Bool

    init(percent: Int, use: @escaping (Int) -> Void) {
        _text = State(initialValue: String(percent))
        self.use = use
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Compactar al")
                TextField("Porcentaje", text: $text)
                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .frame(width: 44).focused($focused).onSubmit(submit)
                    .accessibilityLabel("Porcentaje de la ventana")
                Text("%")
                Button("Usar", action: submit).disabled(percent == nil)
            }
            Text("Entre el \(CompactionPoint.percents.lowerBound) y el \(CompactionPoint.percents.upperBound).")
                .font(.caption).foregroundStyle(percent == nil ? Theme.warning : Theme.secondary)
        }
        .padding(14)
        .onAppear { focused = true }
    }

    // MARK: - Propiedades privadas

    private var percent: Int? {
        guard case let .percent(value)? = CompactionPoint(argument: text) else { return nil }
        return value
    }

    // MARK: - Métodos privados

    private func submit() {
        if let percent { use(percent) }
    }
}
