@testable import AlfalfaKit
import XCTest

/// El filtro de Table y List: los mismos vectores que pasan el motor (`filas_visibles`) y la web (`filasVisibles`).
final class ScreenFilterTests: XCTestCase {

    func testTheSharedVectorsGiveTheSameRows() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/conformidad/pacai-ui-filtro.json")
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        let vectors = try XCTUnwrap(data["vectores"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(vectors.count, 15)
        for vector in vectors {
            let id = try XCTUnwrap(vector["id"] as? String)
            let nodes = try XCTUnwrap(vector["nodos"] as? [[String: Any]]).compactMap(ScreenNode.init(json:))
            let byId = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            let node = try XCTUnwrap(byId[XCTUnwrap(vector["nodo"] as? String)], id)
            let state = ScreenValue.dictionary(vector["estado"])
            XCTAssertEqual(node.visibleRows(in: state, nodes: byId), vector["esperado"] as? [Int], id)
        }
    }

    func testTheTextCopyShowsOnlyTheFilteredRows() throws {
        let data: [String: Any] = ["view": "tickets", "op": "replace", "rev": 1, "nodes": [
            ["id": "root", "component": "Stack", "children": ["prio", "tabla"]],
            ["id": "prio", "component": "Select", "props": ["name": "prio", "label": "Prioridad", "options": [
                ["value": "", "label": "Todas"], ["value": "alta", "label": "Alta"]]]],
            ["id": "tabla", "component": "Table", "props": [
                "columns": [["key": "id", "label": "Id"], ["key": "prio", "label": "Prioridad"]],
                "rows": [["id": "T-1", "prio": "Alta"], ["id": "T-2", "prio": "Baja"]],
                "filter": ["$": "prio", "key": "prio"]]]
        ], "state": ["prio": "alta"]]
        let screen = try XCTUnwrap(Screen(name: "tickets").applying(XCTUnwrap(ScreenUpdate(json: data))))
        XCTAssertTrue(screen.markdown().contains("| T-1 | Alta |"))
        XCTAssertFalse(screen.markdown().contains("T-2"))
        XCTAssertTrue(screen.markdown(state: ["prio": .string("")]).contains("T-2"), "sin elegir, todas")
    }

    func testWhenTheFilterLeavesNoRowsTheTextSaysSo() throws {
        let data: [String: Any] = ["view": "v", "op": "replace", "rev": 1, "nodes": [
            ["id": "root", "component": "Stack", "children": ["tabla", "gente", "vacia"]],
            ["id": "tabla", "component": "Table", "props": [
                "columns": [["key": "id", "label": "Id"]], "rows": [["id": "T-1"]], "search": ["$": "q"]]],
            ["id": "gente", "component": "List", "props": ["items": [["id": "a", "title": "Ana"]], "search": ["$": "q"]]],
            ["id": "vacia", "component": "Table", "props": ["columns": [["key": "id"]], "rows": []]]
        ], "state": ["q": "zzz"]]
        let screen = try XCTUnwrap(Screen(name: "v").applying(XCTUnwrap(ScreenUpdate(json: data))))
        XCTAssertEqual(screen.markdown().components(separatedBy: "*Sin resultados*").count - 1, 2,
                       "la tabla y la lista filtradas lo dicen; la tabla que ya venía vacía, no")
        XCTAssertFalse(screen.markdown(state: ["q": .string("")]).contains("Sin resultados"))
    }
}

/// `si`: un nodo sólo se ve mientras un Select guarda un valor (un panel por mes, por ejemplo).
final class ScreenVisibilityTests: XCTestCase {

    private func screen(state: [String: Any]) throws -> Screen {
        let data: [String: Any] = ["view": "v", "op": "replace", "rev": 1, "nodes": [
            ["id": "root", "component": "Stack", "children": ["mes", "marzo", "abril"]],
            ["id": "mes", "component": "Select", "props": ["name": "mes", "label": "Mes", "options": [
                ["value": "marzo", "label": "Marzo"], ["value": "abril", "label": "Abril"]]]],
            ["id": "marzo", "component": "Stack", "props": ["si": ["$": "mes", "es": "marzo"]], "children": ["t1"]],
            ["id": "t1", "component": "Text", "props": ["text": "Ventas de marzo"]],
            ["id": "abril", "component": "Text", "props": ["text": "Ventas de abril", "si": ["$": "mes", "es": "abril"]]]
        ], "state": state]
        return try XCTUnwrap(Screen(name: "v").applying(XCTUnwrap(ScreenUpdate(json: data))))
    }

    func testOnlyThePanelOfTheChosenValueIsShownWithItsChildren() throws {
        let marzo = try screen(state: ["mes": "marzo"]).markdown()
        XCTAssertTrue(marzo.contains("Ventas de marzo"))
        XCTAssertFalse(marzo.contains("Ventas de abril"))
        let abril = try screen(state: ["mes": "abril"]).markdown()
        XCTAssertFalse(abril.contains("Ventas de marzo"), "el hijo se esconde con su padre")
        XCTAssertTrue(abril.contains("Ventas de abril"))
    }

    func testWithoutAValueNothingConditionalIsShownAndNfcMatches() throws {
        let vacia = try screen(state: [:]).markdown()
        XCTAssertFalse(vacia.contains("Ventas de"))
        let node = ScreenNode(json: ["id": "x", "component": "Text", "props": ["text": "Café",
                                     "si": ["$": "k", "es": "caf\u{e9}"]]])!
        XCTAssertTrue(node.isVisible(in: ["k": .string("cafe\u{301}")]))
        XCTAssertFalse(node.isVisible(in: ["k": .number(1)]))
        XCTAssertTrue(ScreenNode(json: ["id": "y", "component": "Text"])!.isVisible(in: [:]), "sin si, siempre")
    }
}
