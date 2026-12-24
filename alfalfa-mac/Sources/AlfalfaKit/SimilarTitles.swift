import Foundation

/// Títulos que en la barra lateral se verían iguales porque empiezan igual y se cortan antes de lo que cambia:
/// «Arregla el carrito cuando se quita…» y «Arregla el carrito cuando el cupón…». Esos se cortan por el medio, para
/// que se vea también cómo acaban.
public enum SimilarTitles {

    // MARK: - Constantes

    /// Lo que mide una letra del título (13 pt), algo más que la media para no contar de más.
    static let letterWidth = 6.4
    /// Del ancho de la barra, lo que no es título: los márgenes, el punto de estado y sus huecos.
    static let margins = 74.0

    // MARK: - Métodos públicos

    /// Las letras de un título que caben en la barra lateral con ese ancho.
    public static func fitting(sidebarWidth: Double) -> Int {
        max(12, Int((sidebarWidth - margins) / letterWidth))
    }

    /// Los `id` de las filas que hay que cortar por el medio. Con el principio igual en dos tercios de lo que cabe, a
    /// la vista son la misma; si además acaban igual, enseñar el final no ayudaría.
    public static func needingEnding(_ rows: [(id: String, title: String)], fitting: Int) -> Set<String> {
        let start = max(8, fitting * 2 / 3), end = max(4, fitting / 3)
        // Sólo el principio y el final: un título puede tener miles de letras, y esto va en cada repintado.
        let parts = rows.map { row in
            (id: row.id, start: row.title.prefix(start).lowercased(), end: String(row.title.suffix(end)),
             isCut: row.title.utf8.count > fitting)
        }
        let endings = Dictionary(grouping: parts, by: \.start).mapValues { Set($0.map(\.end)).count }
        return Set(parts.filter { $0.isCut && (endings[$0.start] ?? 0) > 1 }.map(\.id))
    }
}
