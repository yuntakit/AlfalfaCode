import Foundation

/// Lo que dice una sesión de la barra lateral al pasar el ratón: el título entero, que en la fila se corta, y debajo
/// su estado y hace cuánto.
public enum SessionHint {

    // MARK: - Constantes

    /// Un encargo largo es su propio título: más no cabe en una ayuda.
    static let titleLimit = 400

    // MARK: - Métodos públicos

    /// `last` es la hora de su último mensaje; nil si está trabajando o no se sabe.
    public static func text(title: String, status: String, last: Date?, now: Date = Date(),
                            calendar: Calendar = .current) -> String {
        let state = status.prefix(1).uppercased() + status.dropFirst()
        let when = last.map { " · " + ago($0, now: now, calendar: calendar) } ?? ""
        return TextPreview.line(title, limit: titleLimit) + "\n" + state + when
    }

    /// «hace un momento», «hace 12 minutos», «hace 3 horas», «ayer», «hace 4 días»; pasada una semana, la fecha.
    public static func ago(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "hace un momento" }
        if seconds < 3600 { return count(Int(seconds / 60), "minuto") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return count(Int(seconds / 3600), "hora") }
        if days == 1 { return "ayer" }
        if days < 7 { return count(days, "día") }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let format = DateFormatter()
        format.locale = Locale(identifier: "es")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = sameYear ? "'el' d 'de' MMMM" : "'el' d 'de' MMMM 'de' yyyy"
        return format.string(from: date)
    }

    // MARK: - Métodos privados

    private static func count(_ value: Int, _ unit: String) -> String {
        "hace \(value) \(unit)\(value == 1 ? "" : "s")"
    }
}

extension Timeline {
    /// La hora del último mensaje, tuyo o del agente.
    public var lastMessageTime: Double? {
        [userTimes.values.max(), agentTimes.values.max()].compactMap { $0 }.max()
    }
}
