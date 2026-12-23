/// El estado de una sesión en la barra lateral, por el color de su punto o de su planta.
public enum SessionTone: CaseIterable, Sendable {
    case working, attention, done, problem, idle

    /// Si hay que escribir el estado junto al punto. El verde ya dice que terminó y la hoja que se mueve, que
    /// trabaja; repetirlo en cada fila le quitaba el sitio al título. El ámbar y el rojo tienen varios motivos (un
    /// permiso, una interrumpida, una fallida) y su texto se queda. También el de quien no distingue los colores o
    /// quita el movimiento: sin ellos el dibujo no lo dice todo.
    public func needsText(withoutColor: Bool, reduceMotion: Bool) -> Bool {
        switch self {
        case .attention, .problem: return true
        case .working: return withoutColor || reduceMotion
        case .done, .idle: return withoutColor
        }
    }
}
