import CoreGraphics

/// Dónde va cada tarjeta del canvas y por dónde pasan sus flechas.
///
/// Los pasos van en filas, en el orden en que pasaron, y un plan nuevo empieza fila. Las flechas de seguir unen cada uno
/// con el siguiente; las de volver salen por arriba y entran en el paso al que se volvió, por los huecos entre tarjetas.
public struct PathLayout: Equatable, Sendable {

    // MARK: - Constantes

    public static let card = CGSize(width: 304, height: 166)
    static let gap = CGSize(width: 36, height: 94)
    static let margin: CGFloat = 28
    /// Con más vueltas que éstas, dibujarlas todas es una maraña: sólo se ven las del paso elegido.
    static let maxReturns = 6
    /// Lo que la punta de la flecha se queda antes de la tarjeta.
    private static let tip: CGFloat = 7
    /// Las flechas de volver, a la derecha del centro, para no pisar las de seguir.
    private static let aside: CGFloat = 40

    public struct Arrow: Equatable, Sendable {
        /// De un paso al siguiente, por los sitios de `frames`; uno pendiente aún no se ha dado.
        public let from: Int
        public let to: Int
        public let isReturn: Bool
        public let isPending: Bool
        /// Los tramos, siempre rectos: la vista redondea las esquinas y pone la punta.
        public let points: [CGPoint]
    }

    public struct Label: Equatable, Sendable {
        public let text: String
        public let isReturn: Bool
        /// Su centro si va encima de la flecha; si va al lado, el borde de la izquierda, a media altura.
        public let place: CGPoint
        public let isCentered: Bool
    }

    // MARK: - Propiedades

    /// Las de los pasos y, detrás, las de lo que queda por hacer.
    public private(set) var frames: [CGRect] = []
    public private(set) var arrows: [Arrow] = []
    public private(set) var labels: [Label] = []
    /// Las marcas de «paso añadido», sobre la flecha que llega a él.
    public private(set) var additions: [CGPoint] = []
    /// Las vueltas no caben todas dibujadas: la tarjeta dice cuántas dio cada paso.
    public let hidesReturns: Bool
    public private(set) var size: CGSize = .zero
    /// Las tarjetas que caben en una fila.
    public let columns: Int

    // MARK: - Inicializadores

    /// `width`: lo que mide el canvas al 100 %. `selected`: el paso que se está mirando.
    public init(_ path: SessionPath, width: CGFloat, selected: Int? = nil) {
        hidesReturns = path.returns.count > Self.maxReturns
        columns = max(1, Int((width - 2 * Self.margin + Self.gap.width) / (Self.card.width + Self.gap.width)))
        let returns = hidesReturns ? path.returns.filter { $0.from == selected } : path.returns
        place(path, returns: returns)
        follow(path)
        goBack(returns, titled: Set(path.steps.filter { $0.newPlan != nil }.map { frames[$0.id].minY }))
        let right = frames.map(\.maxX).max() ?? 0, bottom = frames.map(\.maxY).max() ?? 0
        size = CGSize(width: max(width, right + Self.margin), height: bottom + Self.margin)
    }

    // MARK: - Métodos públicos

    /// Cómo se ve entero lo más grande posible: a qué tamaño y con qué ancho, que decide cuántas tarjetas van por fila.
    /// Sin ancho, basta el del canvas. `columns`: las que ya van por fila; si así se ve casi igual, ninguna cambia de sitio.
    public static func fitting(_ path: SessionPath, in area: CGSize, keeping columns: Int? = nil) -> (zoom: CGFloat, width: CGFloat?) {
        func fit(_ width: CGFloat) -> (zoom: CGFloat, width: CGFloat) {
            let size = PathLayout(path, width: width).size
            return (min(1, area.width / size.width, area.height / size.height), width)
        }
        func row(_ columns: Int) -> CGFloat { 2 * margin + CGFloat(columns) * (card.width + gap.width) - gap.width }
        var best: (zoom: CGFloat, width: CGFloat?) = (fit(area.width).zoom, nil)
        for columns in 1...max(1, min(12, path.steps.count + path.pending.count)) where best.zoom < 1 {
            let other = fit(row(columns))
            if other.zoom > best.zoom { best = other }
        }
        guard let columns, case let same = fit(row(columns)), same.zoom >= best.zoom * 0.9 else { return best }
        return same
    }

    // MARK: - Métodos privados

    private mutating func place(_ path: SessionPath, returns: [PathReturn]) {
        let step = CGSize(width: Self.card.width + Self.gap.width, height: Self.card.height + Self.gap.height)
        var column = 0, row = 0
        for index in 0..<(path.steps.count + path.pending.count) {
            if column == columns || (column > 0 && path.steps.indices.contains(index) && path.steps[index].newPlan != nil) {
                (column, row) = (0, row + 1)
            }
            frames.append(CGRect(origin: CGPoint(x: Self.margin + CGFloat(column) * step.width, y: CGFloat(row) * step.height),
                                 size: Self.card))
            column += 1
        }
        // Una vuelta dentro de la primera fila pasa por encima de ella: hay que hacerle sitio.
        let overTheTop = returns.contains { frames[$0.from].minY == 0 }
        frames = frames.map { $0.offsetBy(dx: 0, dy: overTheTop ? 56 : 30) }
    }

    private mutating func follow(_ path: SessionPath) {
        for to in frames.indices.dropFirst() {
            let start = frames[to - 1], end = frames[to]
            let step = path.steps.indices.contains(to) ? path.steps[to] : nil
            let points: [CGPoint]
            var addition: CGPoint
            if start.minY == end.minY {
                points = [CGPoint(x: start.maxX, y: start.midY), CGPoint(x: end.minX - Self.tip, y: end.midY)]
                addition = CGPoint(x: start.maxX + 12, y: start.midY)
            } else {
                let turn = start.maxY + 28, x = start.midX == end.midX ? start.midX : start.midX - Self.aside
                points = x == end.midX ? [CGPoint(x: x, y: start.maxY), CGPoint(x: x, y: end.minY - Self.tip)]
                    : [CGPoint(x: x, y: start.maxY), CGPoint(x: x, y: turn), CGPoint(x: end.midX, y: turn),
                       CGPoint(x: end.midX, y: end.minY - Self.tip)]
                addition = CGPoint(x: x, y: start.maxY + 14)
            }
            arrows.append(Arrow(from: to - 1, to: to, isReturn: false, isPending: step == nil, points: points))
            if step?.isAdded == true { additions.append(addition) }
            if let cause = step?.newPlan {
                labels.append(Label(text: cause.label, isReturn: false, place: CGPoint(x: end.midX + 9, y: end.minY - 23),
                                    isCentered: false))
            }
        }
    }

    /// Las de un mismo paso salen juntas, por un carril del hueco que tiene encima, y cada una va a su destino.
    /// `titled`: las filas donde empieza un plan, que en ese hueco llevan su letrero.
    private mutating func goBack(_ returns: [PathReturn], titled: Set<CGFloat>) {
        var arrivals: [Int: Int] = [:]
        var lanes: [CGFloat: Int] = [:]
        for from in Set(returns.map(\.from)).sorted() {
            let mine = returns.filter { $0.from == from }, start = frames[from]
            let lane = CGFloat(min(lanes[start.minY, default: 0], 2))
            lanes[start.minY, default: 0] += 1
            let height = start.minY - (titled.contains(start.minY) ? 44 + lane * 9 : 22 + lane * 18)
            // Al primero de una fila le llega por el centro la flecha del anterior: la suya sale al lado.
            let isEntered = frames[from - 1].minY != start.minY
            let out = start.midX + (isEntered || mine.contains { frames[$0.to].midX == start.midX } ? Self.aside : 0)
            var nearest = CGFloat.infinity
            for back in mine {
                let end = frames[back.to]
                let into = end.midX + Self.aside + CGFloat(arrivals[back.to, default: 0]) * 12
                arrivals[back.to, default: 0] += 1
                if abs(into - out) < abs(nearest - out) { nearest = into }
                var points = [CGPoint(x: out, y: start.minY), CGPoint(x: out, y: height)]
                if end.minY == start.minY {
                    points += [CGPoint(x: into, y: height), CGPoint(x: into, y: end.minY - Self.tip)]
                } else if start.minY - end.maxY <= Self.gap.height {
                    points += [CGPoint(x: into, y: height), CGPoint(x: into, y: end.maxY + Self.tip)]
                } else {
                    // Con filas en medio sube por el pasillo de al lado, no por detrás de las tarjetas.
                    let aisle = end.maxX + Self.gap.width / 2, below = end.maxY + Self.gap.height - 22
                    points += [CGPoint(x: aisle, y: height), CGPoint(x: aisle, y: below), CGPoint(x: into, y: below),
                               CGPoint(x: into, y: end.maxY + Self.tip)]
                }
                arrows.append(Arrow(from: from, to: back.to, isReturn: true, isPending: false, points: Self.straight(points)))
            }
            let isUpright = abs(nearest - out) < Self.aside
            labels.append(Label(text: mine.count == 1 ? mine[0].label : "volvió a \(mine.count) pasos", isReturn: true,
                                place: CGPoint(x: isUpright ? out + 5 : (out + nearest) / 2, y: height), isCentered: !isUpright))
        }
    }

    /// Sin los tramos que no miden nada, que la vista redondearía.
    private static func straight(_ points: [CGPoint]) -> [CGPoint] {
        let distinct = points.reduce(into: [CGPoint]()) { if $0.last != $1 { $0.append($1) } }
        return distinct.enumerated().filter { index, point in
            guard index > 0, index < distinct.count - 1 else { return true }
            let before = distinct[index - 1], after = distinct[index + 1]
            return !(before.x == point.x && point.x == after.x) && !(before.y == point.y && point.y == after.y)
        }.map(\.element)
    }
}

extension NewPlanCause {
    /// Lo que se lee donde empieza el plan nuevo.
    public var label: String {
        switch self {
        case .message: return "Plan nuevo, tras tu mensaje"
        case .compaction: return "Plan nuevo: se compactó el contexto"
        case .other: return "Plan nuevo"
        }
    }
}
