import XCTest
@testable import AlfalfaKit

final class ScriptApprovalTests: XCTestCase {
    func testThePermissionCarriesTheScriptItRuns() {
        let line = #"{"version":2,"tipo":"permiso","id":"p1","argv":["zsh","c.zsh"],"proposito":"Compilar","#
            + #""motivo":"salir_sandbox","para_sesion":true,"guion":{"ruta":"/t/c.zsh","sha256":"1a2b3c4d5e6f7788","#
            + #""bytes":9,"texto":"echo dos\n","sha256_anterior":"00","diff":"-echo uno\n+echo dos\n","aviso":"Sólo este."}}"#
        guard case let .permission(request)? = AlfalfaMessage.decode(line: line) else { return XCTFail("permiso") }
        XCTAssertEqual(request.script?.text, "echo dos\n")
        XCTAssertEqual(request.script?.summary, "c.zsh · SHA-256 1a2b3c4d5e6f · cambió desde que lo aprobaste")
        XCTAssertNil(request.alwaysPrefix)
    }

    func testDenialsAndJobPermissionsOnStdio() {
        XCTAssertEqual(AlfalfaCommand.denial(id: "p1", kind: .change, note: "con 900 s").line,
                       #"{"aprobado":false,"id":"p1","negativa":"corregir","texto":"con 900 s","tipo":"permiso"}"# + "\n")
        XCTAssertEqual(AlfalfaCommand.allowInJob(id: "p1").line,
                       #"{"aprobado":true,"en_encargo":true,"id":"p1","tipo":"permiso"}"# + "\n")
        XCTAssertEqual(AlfalfaCommand.removeJobPermission("a1").line,
                       #"{"quitar":"a1","tipo":"permisos_encargo"}"# + "\n")
    }

    func testTheListOfJobPermissions() {
        let line = #"{"version":2,"tipo":"permisos_encargo","permisos":[{"id":"a1","tipo":"guion","texto":"/t/c.zsh"}]}"#
        guard case let .jobPermissions(rows)? = AlfalfaMessage.decode(line: line) else { return XCTFail("lista") }
        XCTAssertEqual(rows.map(\.id), ["a1"])
        var timeline = Timeline()
        timeline.apply(.jobPermissions(rows))
        XCTAssertEqual(timeline.jobPermissions, rows)
    }
}
