@testable import AlfalfaKit
import XCTest

/// Las líneas que cambian de una versión de un archivo a otra: tienen que decir lo mismo que `git diff`.
final class LineDiffTests: XCTestCase {

    func testAChangeWithItsContext() {
        let old = (1...12).map { "línea \($0)" }.joined(separator: "\n") + "\n"
        let new = old.replacingOccurrences(of: "línea 6\n", with: "línea seis\nlínea seis y media\n")
        let file = LineDiff.file("a.txt", from: old, to: new)
        XCTAssertEqual([file.added, file.removed], [2, 1])
        XCTAssertEqual(file.lines.map(\.text), ["@@ -3,7 +3,8 @@", " línea 3", " línea 4", " línea 5", "-línea 6", "+línea seis",
                                                "+línea seis y media", " línea 7", " línea 8", " línea 9"])
        XCTAssertEqual(file.lines.map(\.id), Array(0..<10))
    }

    func testANewFileADeletedOneAndTheSame() {
        let new = LineDiff.file("a.txt", from: "", to: "uno\ndos\n", isNew: true)
        XCTAssertEqual([new.added, new.removed], [2, 0])
        XCTAssertTrue(new.isNew)
        XCTAssertEqual(new.lines.map(\.text), ["@@ -0,0 +1,2 @@", "+uno", "+dos"])
        XCTAssertEqual(LineDiff.file("a.txt", from: "uno\n", to: "").lines.map(\.text), ["@@ -1 +0,0 @@", "-uno"])
        XCTAssertEqual(LineDiff.file("a.txt", from: "uno\r\ndos\r\n", to: "uno\ndos").lines, [])
    }

    func testChangesFarApartGoInTheirOwnHunk() {
        let old = (1...40).map(String.init), new = old.map { ["5", "30"].contains($0) ? "x" + $0 : $0 }
        let file = LineDiff.file("a", from: old.joined(separator: "\n"), to: new.joined(separator: "\n"))
        XCTAssertEqual(file.lines.filter { $0.kind == .meta }.map(\.text), ["@@ -2,7 +2,7 @@", "@@ -27,7 +27,7 @@"])
    }

    /// Con textos al azar, aplicar los cambios a la versión de antes da la de después, y nunca hay una comparación más corta.
    func testTheChangesTurnOneVersionIntoTheOther() {
        var random = Repeatable(seed: 7)
        for _ in 0..<300 {
            let old = (0..<Int.random(in: 0...30, using: &random)).map { _ in "\(Int.random(in: 0...6, using: &random))"[...] }
            let new = (0..<Int.random(in: 0...30, using: &random)).map { _ in "\(Int.random(in: 0...6, using: &random))"[...] }
            let changes = LineDiff.changes(from: old, to: new)
            XCTAssertEqual(apply(changes, to: old, taking: new), new)
            let edits = changes.reduce(0) { $0 + $1.old.count + $1.new.count }
            XCTAssertEqual(edits, old.count + new.count - 2 * commonLength(old, new))
        }
    }

    /// Dos archivos grandes que casi no se parecen: se compara por trozos, sin tardar segundos.
    func testTwoBigDifferentFilesDoNotTakeSeconds() {
        let old = (0..<8_000).map { $0 % 50 == 0 ? "// Sección \($0)" : "viejo \($0)" }.map { $0[...] }
        let new = (0..<8_000).map { $0 % 50 == 0 ? "// Sección \($0)" : "nuevo \($0)" }.map { $0[...] }
        let start = Date()
        let changes = LineDiff.changes(from: old, to: new)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertEqual(changes.count, 160, "las secciones siguen en su sitio")
        XCTAssertEqual(apply(changes, to: old, taking: new), new)
    }

    // MARK: - Métodos privados

    private func apply(_ changes: [LineDiff.Change], to old: [Substring], taking new: [Substring]) -> [Substring] {
        var result: [Substring] = [], line = 0
        for change in changes {
            result += old[line..<change.old.lowerBound] + new[change.new]
            line = change.old.upperBound
        }
        return result + old[line...]
    }

    private func commonLength(_ a: [Substring], _ b: [Substring]) -> Int {
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var corner = 0
            for (index, y) in b.enumerated() {
                let above = row[index + 1]
                row[index + 1] = x == y ? corner + 1 : max(above, row[index])
                corner = above
            }
        }
        return row[b.count]
    }
}

/// Números que parecen al azar y salen siempre iguales.
private struct Repeatable: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
