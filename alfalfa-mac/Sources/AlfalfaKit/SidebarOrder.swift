import Foundation

/// Recorrer la barra lateral con el teclado, en el orden en que se ve.
public enum SidebarOrder {
    /// La fila a la que se pasa desde `current` (nil: ninguna elegida) al bajar (`step` 1) o al subir (−1), saltando
    /// las de una carpeta plegada. nil si por ese lado no queda ninguna.
    public static func neighbor(of current: Int?, step: Int, visible: [Bool]) -> Int? {
        guard step != 0 else { return nil }
        let direction = step > 0 ? 1 : -1
        var index = (current ?? -1) + direction
        while visible.indices.contains(index) {
            if visible[index] { return index }
            index += direction
        }
        return nil
    }
}
