@testable import AlfalfaKit
import XCTest

final class DiffHunkTests: XCTestCase {

    func testEveryHeaderStartsAHunk() {
        let hunks = DiffHunk.split(lines(.meta, .context, .removed, .added, .added, .meta, .added))
        XCTAssertEqual(hunks.map(\.header), ["0", "5"])
        XCTAssertEqual(hunks.map { $0.lines.map(\.text) }, [["1", "2", "3", "4"], ["6"]])
        XCTAssertEqual(hunks.map(\.id), [0, 1])
    }

    func testWhatComesBeforeTheFirstHeaderIsKept() {
        let hunks = DiffHunk.split(lines(.context, .added, .meta, .context))
        XCTAssertEqual(hunks.map(\.header), [nil, "2"])
        XCTAssertEqual(hunks.first?.lines.count, 2)
        XCTAssertEqual(DiffHunk.split([]), [])
    }

    /// Las seguidas de la misma clase comparten fondo; ninguna línea se pierde ni cambia de sitio.
    func testRunsJoinNeighboursOfTheSameKind() {
        let hunk = DiffHunk(id: 0, header: nil, lines: lines(.context, .context, .removed, .added, .added, .context))
        XCTAssertEqual(hunk.runs.map(\.kind), [.context, .removed, .added, .context])
        XCTAssertEqual(hunk.runs.map(\.lines.count), [2, 1, 2, 1])
        XCTAssertEqual(hunk.runs.flatMap(\.lines), hunk.lines)
        XCTAssertEqual(hunk.runs.map(\.id), [0, 1, 2, 3])
    }

    /// Sólo el contexto en blanco de los bordes: ni el de en medio ni una línea en blanco que se añadió.
    func testBlankContextAroundAHunkIsLeftOut() {
        let texts: [(DiffLine.Kind, String)] = [(.context, " "), (.context, " def a():"), (.context, ""), (.added, "+"),
                                                (.context, ""), (.context, "  ")]
        let hunk = DiffHunk(id: 0, header: "@@", lines: texts.enumerated().map {
            DiffLine(id: $0.offset, kind: $0.element.0, text: $0.element.1)
        })
        XCTAssertEqual(hunk.trimmed.lines.map(\.id), [1, 2, 3])
        XCTAssertEqual(hunk.trimmed.header, "@@")
        XCTAssertEqual(DiffHunk(id: 0, header: nil, lines: lines(.added)).trimmed.lines.count, 1)
        let blank = DiffHunk(id: 0, header: nil, lines: [DiffLine(id: 0, kind: .context, text: " ")])
        XCTAssertEqual(blank.trimmed.lines, [])
    }

    // MARK: - Métodos privados

    private func lines(_ kinds: DiffLine.Kind...) -> [DiffLine] {
        kinds.enumerated().map { DiffLine(id: $0.offset, kind: $0.element, text: "\($0.offset)") }
    }
}
