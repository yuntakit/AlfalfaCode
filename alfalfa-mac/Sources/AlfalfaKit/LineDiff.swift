import Foundation

/// Qué líneas cambian de una versión de un archivo a otra, con el aspecto de un `git diff`.
enum LineDiff {

    // MARK: - Constantes

    /// Las líneas iguales que se enseñan alrededor de un cambio.
    static let context = 3
    /// Con más cambios que éstos seguidos se deja de buscar la comparación más corta: dos archivos que no se parecen
    /// tardarían segundos, y no se leería mejor.
    static let maxEdits = 1_000

    /// Líneas de una versión que se cambiaron por otras de la siguiente. Si uno de los tramos está vacío, sólo se
    /// añadieron o sólo se quitaron.
    struct Change: Equatable {
        var old: Range<Int>
        var new: Range<Int>
    }

    // MARK: - Métodos públicos

    static func file(_ path: String, from old: String, to new: String, isNew: Bool = false, maxLines: Int = 400) -> DiffFile {
        let before = lines(of: old), after = lines(of: new)
        let changes = changes(from: before, to: after)
        var file = DiffFile(path: path, added: changes.reduce(0) { $0 + $1.new.count },
                            removed: changes.reduce(0) { $0 + $1.old.count }, isNew: isNew)
        func append(_ kind: DiffLine.Kind, _ text: String) {
            guard file.lines.count < maxLines else { return }
            file.lines.append(DiffLine(id: file.lines.count, kind: kind, text: text))
        }
        for hunk in hunks(changes) {
            let first = hunk[0], last = hunk[hunk.count - 1]
            let lead = min(context, first.old.lowerBound), tail = min(context, before.count - last.old.upperBound)
            let olds = (first.old.lowerBound - lead)..<(last.old.upperBound + tail)
            let news = (first.new.lowerBound - lead)..<(last.new.upperBound + tail)
            append(.meta, "@@ -\(place(olds)) +\(place(news)) @@")
            var line = olds.lowerBound
            for change in hunk {
                for index in line..<change.old.lowerBound { append(.context, " " + before[index]) }
                for index in change.old { append(.removed, "-" + before[index]) }
                for index in change.new { append(.added, "+" + after[index]) }
                line = change.old.upperBound
            }
            for index in line..<olds.upperBound { append(.context, " " + before[index]) }
        }
        return file
    }

    static func changes(from old: [Substring], to new: [Substring]) -> [Change] {
        // Con un número por línea distinta, comparar dos es comparar enteros.
        var numbers: [Substring: Int] = [:]
        func number(_ line: Substring) -> Int {
            if let known = numbers[line] { return known }
            numbers[line] = numbers.count
            return numbers.count - 1
        }
        let a = old.map(number), b = new.map(number)
        var changes: [Change] = []
        compare(a, a.indices, b, b.indices, into: &changes)
        return changes
    }

    // MARK: - Métodos privados

    private static func lines(of text: String) -> [Substring] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// Como en git: la primera línea, contando desde 1, y cuántas; un tramo vacío va detrás de la que lo precede.
    private static func place(_ range: Range<Int>) -> String {
        "\(range.isEmpty ? range.lowerBound : range.lowerBound + 1)" + (range.count == 1 ? "" : ",\(range.count)")
    }

    /// Los cambios que se enseñan juntos: sus líneas de alrededor se tocan.
    private static func hunks(_ changes: [Change]) -> [[Change]] {
        changes.reduce(into: []) { hunks, change in
            if let last = hunks.last?.last, change.old.lowerBound - last.old.upperBound <= 2 * context {
                hunks[hunks.count - 1].append(change)
            } else {
                hunks.append([change])
            }
        }
    }

    private static func compare(_ a: [Int], _ old: Range<Int>, _ b: [Int], _ new: Range<Int>, into changes: inout [Change]) {
        var old = old, new = new
        while let x = old.first, let y = new.first, a[x] == b[y] {
            old = (x + 1)..<old.upperBound
            new = (y + 1)..<new.upperBound
        }
        while let x = old.last, let y = new.last, a[x] == b[y] {
            old = old.lowerBound..<x
            new = new.lowerBound..<y
        }
        guard !old.isEmpty, !new.isEmpty else {
            if !old.isEmpty || !new.isEmpty { changes.append(Change(old: old, new: new)) }
            return
        }
        if let same = shortest(a[old], b[new]) {
            append(same, old, new, to: &changes)
            return
        }
        // Demasiado distintos: se parte por las líneas que sólo salen una vez en cada versión, y cada trozo por su lado.
        let anchors = anchors(a[old], b[new])
        guard !anchors.isEmpty else {
            changes.append(Change(old: old, new: new))
            return
        }
        var from = (old.lowerBound, new.lowerBound)
        for (x, y) in anchors + [(old.upperBound, new.upperBound)] {
            compare(a, from.0..<x, b, from.1..<y, into: &changes)
            from = (x + 1, y + 1)
        }
    }

    /// Lo que queda entre las líneas iguales.
    private static func append(_ same: [(Int, Int)], _ old: Range<Int>, _ new: Range<Int>, to changes: inout [Change]) {
        var from = (old.lowerBound, new.lowerBound)
        for (x, y) in same + [(old.upperBound, new.upperBound)] {
            if from.0 < x || from.1 < y { changes.append(Change(old: from.0..<x, new: from.1..<y)) }
            from = (x + 1, y + 1)
        }
    }

    /// Las líneas iguales de la comparación más corta (Myers, 1986); nil si hacen falta más de `maxEdits` cambios.
    private static func shortest(_ a: ArraySlice<Int>, _ b: ArraySlice<Int>) -> [(Int, Int)]? {
        let limit = min(a.count + b.count, maxEdits), middle = limit + 1
        var reach = [Int](repeating: 0, count: 2 * limit + 3)
        var rounds: [[Int]] = []
        for edits in 0...limit {
            rounds.append(Array(reach[(middle - edits)...(middle + edits)]))
            for diagonal in stride(from: -edits, through: edits, by: 2) {
                let down = reach[middle + diagonal + 1], right = reach[middle + diagonal - 1] + 1
                var x = diagonal == -edits || (diagonal != edits && right <= down) ? down : right
                while x < a.count, x - diagonal < b.count, a[a.startIndex + x] == b[b.startIndex + x - diagonal] { x += 1 }
                reach[middle + diagonal] = x
                if x >= a.count, x - diagonal >= b.count { return path(rounds, a, b) }
            }
        }
        return nil
    }

    /// Deshace el camino de `shortest` desde el final, apuntando las líneas iguales.
    private static func path(_ rounds: [[Int]], _ a: ArraySlice<Int>, _ b: ArraySlice<Int>) -> [(Int, Int)] {
        var (x, y) = (a.count, b.count)
        var same: [(Int, Int)] = []
        for edits in stride(from: rounds.count - 1, through: 0, by: -1) {
            var (startX, startY) = (0, 0)
            if edits > 0 {
                let reach = rounds[edits], diagonal = x - y
                let goesDown = diagonal == -edits
                    || (diagonal != edits && reach[diagonal - 1 + edits] + 1 <= reach[diagonal + 1 + edits])
                startX = goesDown ? reach[diagonal + 1 + edits] : reach[diagonal - 1 + edits]
                startY = startX - (goesDown ? diagonal + 1 : diagonal - 1)
            }
            while x > startX, y > startY {
                x -= 1
                y -= 1
                same.append((a.startIndex + x, b.startIndex + y))
            }
            (x, y) = (startX, startY)
        }
        return same.reversed()
    }

    /// Las líneas que salen una sola vez en cada versión y en el mismo orden en las dos.
    private static func anchors(_ a: ArraySlice<Int>, _ b: ArraySlice<Int>) -> [(Int, Int)] {
        func once(_ lines: ArraySlice<Int>) -> [Int: Int] {
            var places: [Int: Int] = [:], repeated: Set<Int> = []
            for index in lines.indices where places.updateValue(index, forKey: lines[index]) != nil { repeated.insert(lines[index]) }
            return places.filter { !repeated.contains($0.key) }
        }
        let inOld = once(a), inNew = once(b)
        let pairs = inOld.compactMap { line, x in inNew[line].map { (x, $0) } }.sorted { $0.0 < $1.0 }
        // La subsecuencia creciente más larga: las que no cambiaron de orden.
        var tops: [Int] = [], previous = [Int?](repeating: nil, count: pairs.count)
        for index in pairs.indices {
            var low = 0, high = tops.count
            while low < high {
                let half = (low + high) / 2
                if pairs[tops[half]].1 < pairs[index].1 { low = half + 1 } else { high = half }
            }
            previous[index] = low > 0 ? tops[low - 1] : nil
            if low == tops.count { tops.append(index) } else { tops[low] = index }
        }
        var chain: [(Int, Int)] = [], next = tops.last
        while let index = next {
            chain.append(pairs[index])
            next = previous[index]
        }
        return chain.reversed()
    }
}
