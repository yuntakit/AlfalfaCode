import Foundation

/// Cuándo la conversación sigue al final, como en Claude Code y Codex: sólo si ya estabas abajo
/// (o acabas de escribir). Si subiste a leer, no te mueve: aparece «Ir al final».
public enum AutoScroll {
    /// Margen para seguir contando como «abajo» aunque falten unos puntos.
    public static let margin: Double = 60

    public static func isAtBottom(offset: Double, visible: Double, content: Double) -> Bool {
        content <= visible || offset + visible >= content - margin
    }

    public static func follows(atBottom: Bool, userJustWrote: Bool) -> Bool {
        atBottom || userJustWrote
    }
}

/// Lo que mide la conversación en un momento: por dónde va, lo que se ve y lo que ocupa entera.
public struct ScrollExtent: Equatable, Sendable {
    public var offset: Double
    public var visible: Double
    public var content: Double

    /// Lo que queda por debajo de lo que se ve.
    public var below: Double { max(0, content - offset - visible) }

    public init(offset: Double, visible: Double, content: Double) {
        self.offset = offset
        self.visible = visible
        self.content = content
    }
}

/// Si la conversación baja sola mientras crece. Una respuesta que se escribe alarga el texto sin moverse la persona:
/// eso no es haber subido a leer. Lo es desplazarse hacia arriba, y entonces no se la mueve hasta que vuelva abajo.
public struct EndFollower: Equatable, Sendable {

    // MARK: - Constantes

    /// Lo que hay que subir para dejar de seguir.
    static let slack: Double = 8
    /// Diferencias menores son redondeo de la pantalla.
    private static let rounding = 0.5

    // MARK: - Propiedades

    public private(set) var isFollowing = true

    // MARK: - Inicializadores

    public init() {}

    // MARK: - Métodos públicos

    public mutating func follow() { isFollowing = true }
    public mutating func stop() { isFollowing = false }

    /// `opened`: lo que cambia de alto lo acaba de abrir o cerrar la persona, y lo que mira tiene que quedarse en su
    /// sitio. Devuelve true si hay que bajar al final.
    public mutating func moved(from old: ScrollExtent, to new: ScrollExtent, opened: Bool = false) -> Bool {
        let shrank = new.content < old.content - Self.rounding, taller = new.visible > old.visible + Self.rounding
        if new.offset < old.offset - Self.rounding, !shrank, !taller {
            if new.below > Self.slack { isFollowing = false }
            return false
        }
        let resized = shrank || taller || new.content > old.content + Self.rounding
            || new.visible < old.visible - Self.rounding
        guard resized else {
            if new.below <= AutoScroll.margin { isFollowing = true }
            return false
        }
        if isFollowing, !opened { return new.below > Self.rounding }
        isFollowing = isFollowing ? new.below <= AutoScroll.margin : new.below <= Self.rounding
        return false
    }
}
