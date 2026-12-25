@testable import AlfalfaKit
import CryptoKit
import XCTest

/// Lo que se ve de un paso al elegirlo: sus órdenes, sus fallos, lo que cambió y en qué se fue el tiempo.
final class StepDetailTests: XCTestCase {

    // MARK: - Órdenes y fallos

    func testOnlyCountsWhatHappenedInTheStep() {
        var work = RecordedWork()
        work.plan("[>] Leer", "[ ] Arreglar")
        work.call("read_file", target: "a.py")
        work.call("read_file", target: "b.py")
        work.plan("[x] Leer", "[>] Arreglar")
        work.call("run_command", description: "Pasar las pruebas", command: "pytest -q", code: 0)
        work.plan("[x] Leer", "[x] Arreglar")
        work.call("run_command", command: "git status", code: 0)
        work.call("wrap_up")
        let details = work.path.steps.map { StepDetail($0, in: work.timeline.items) }
        XCTAssertEqual(details.map(\.actions), [2, 1])
        XCTAssertEqual(details[0].summary, "Leyó 2 archivos")
        XCTAssertEqual(details[1].commands.map(\.description), ["Pasar las pruebas"])
        XCTAssertEqual(details[1].failures, [])
    }

    func testTheSameFailureIsOneAndSaysIfItWorkedLater() {
        var work = RecordedWork()
        work.plan("[>] Arreglar", "[ ] Probar")
        for _ in 0..<2 { work.call("edit_file", ["error": "No se encontraron las líneas en /tmp/x/carrito.py: revisa."], target: "carrito.py") }
        work.edit("carrito.py", from: "a", to: "b")
        work.call("run_command", ["output": "Traceback\n  x\nKeyError: 'total'\n", "exit_code": 1], description: "Pasar las pruebas",
                  command: "/tmp/alfalfa-1/python /tmp/alfalfa-1/probar.py", code: 1)
        work.call("run_command", ["output": "2 failed", "exit_code": 2], description: "Compilar", command: "make", code: 2)
        work.call("list_directory", ["error": "Se esperaba un directorio."], description: "Explorar pruebas", target: "pruebas")
        work.call("run_command", ["output": "bien"], description: "Repetir las pruebas",
                  command: "/tmp/alfalfa-2/python /tmp/alfalfa-2/probar.py", code: 0)
        let detail = StepDetail(work.path.steps[0], in: work.timeline.items)
        // El primero ya nombra el archivo: decir además que lo editaba sería repetirlo.
        XCTAssertEqual(detail.failures.map(\.what), [nil, "Pasar las pruebas", "Compilar", "Explorar pruebas"])
        XCTAssertEqual(detail.failures.map(\.reason), ["No se encontraron las líneas en carrito.py", "KeyError: 'total'", "2 failed",
                                                       "Se esperaba un directorio."])
        XCTAssertEqual(detail.failures.map(\.count), [2, 1, 1, 1])
        XCTAssertEqual(detail.failures.map(\.exitCode), [nil, 1, 2, nil])
        XCTAssertEqual(detail.failures.map(\.isFixed), [true, true, false, false])
        XCTAssertEqual(detail.failureCount, 5)
    }

    func testAnAnswerIsNotAFailure() {
        var work = RecordedWork()
        work.plan("[>] Mirar", "[ ] Probar")
        work.call("run_command", ["output": "", "exit_code": 1], command: "/usr/bin/grep -rn TODO .", code: 1, disposition: "failure")
        work.call("run_command", ["output": "1c1", "exit_code": 1], command: "diff a b", code: 1)
        work.call("command_status", ["proceso": "p1", "vivo": false, "exit_code": -15, "detenido": true], code: -15)
        work.call("run_command", ["output": "grep: nada: No such file", "exit_code": 2], command: "grep x nada", code: 2)
        work.call("search", ["error": "Esta misma llamada ya se repitió 3 veces sin que cambiara nada en el proyecto; no se ejecutó."])
        let detail = StepDetail(work.path.steps[0], in: work.timeline.items)
        XCTAssertEqual(detail.failures.map(\.exitCode), [2])
        XCTAssertEqual(detail.repeats, 1)
        // La conversación dice lo mismo, abierta y plegada.
        guard case let .events(_, events)? = work.timeline.items.last else { return XCTFail("un grupo") }
        XCTAssertEqual(ToolCalls.calls(from: events).filter(\.failed).count, 2)
        XCTAssertEqual(ToolCalls.outline(of: events).calls.filter(\.failed).count, 2)
    }

    func testACommandInTheBackgroundEndsWhenItEnds() {
        var work = RecordedWork()
        work.plan("[>] Medir", "[ ] Contar")
        work.call("run_command", ["output": "Empiezo", "exit_code": NSNull(), "proceso": "p1", "en_segundo_plano": true],
                  description: "Medir con seis pedidos", command: "python medir.py", lasting: 5)
        work.call("command_status", ["proceso": "p1", "vivo": true, "exit_code": NSNull(), "salida_nueva": "Voy por 3"], lasting: 60)
        work.call("command_status", ["proceso": "p1", "vivo": false, "exit_code": 1, "salida_nueva": "Error: sin disco\n"], code: 1,
                  lasting: 30)
        work.call("command_status", ["proceso": "p1", "vivo": false, "exit_code": 1, "salida_nueva": ""], code: 1)
        let detail = StepDetail(work.path.steps[0], in: work.timeline.items)
        XCTAssertEqual(detail.commands.count, 1)
        XCTAssertTrue(detail.commands[0].failed)
        XCTAssertEqual(detail.commands[0].exitCode, 1)
        XCTAssertEqual(detail.commands[0].output, "Empiezo\nError: sin disco\n")
        XCTAssertEqual((detail.commands[0].endTime ?? 0) - (detail.commands[0].startTime ?? 0), 97, accuracy: 0.01)
        XCTAssertEqual(detail.failures.map(\.what), ["Medir con seis pedidos"])
        XCTAssertEqual(detail.failures.map(\.reason), ["Error: sin disco"])
        XCTAssertEqual(detail.failureCount, 1, "preguntar otra vez no la vuelve a romper")
    }

    // MARK: - Imágenes

    func testImagesLookedAtAndCreated() {
        var work = RecordedWork()
        work.plan("[>] Dibujar", "[ ] Probar")
        work.call("generate_image", ["path": "arte/fondo.png"])
        work.call("inspect_image", target: "arte/fondo.png")
        work.call("inspect_image", ["error": "El modelo no contestó."], target: "arte/fondo.png")
        let images = StepDetail(work.path.steps[0], in: work.timeline.items).images
        XCTAssertEqual(images.map(\.name), ["fondo.png"])
        XCTAssertTrue(images[0].isCreated)
        XCTAssertEqual([images[0].looks, images[0].unanswered], [2, 1])
    }

    // MARK: - Tiempo

    func testTheTimeAddsUpToTheStep() {
        var work = RecordedWork()
        work.plan("[>] Medir", "[ ] Contar")
        work.call("run_command", command: "pytest", code: 0, lasting: 30, after: 10)
        work.call("read_file", target: "a.py", lasting: 5, after: 15)
        work.call("inspect_image", target: "a.png", lasting: 20, after: 0)
        work.plan("[x] Medir", "[>] Contar", after: 20)
        let step = work.path.steps[0]
        let detail = StepDetail(step, in: work.timeline.items)
        XCTAssertEqual(detail.time.map(\.kind), [.thinking, .commands, .images, .files])
        XCTAssertEqual(detail.time.map(\.seconds), [45, 30, 20, 5])
        XCTAssertEqual(detail.time.reduce(0) { $0 + $1.seconds }, step.worked, accuracy: 0.01)
    }

    // MARK: - Archivos

    func testWhatChangedFromTheFirstEditToTheLast() throws {
        let files = try Kept()
        let first = try files.keep("uno\ndos\ntres\n"), middle = try files.keep("uno\nDOS\ntres\n")
        let last = try files.keep("uno\ndos\ntres\ncuatro\n")
        var work = RecordedWork()
        work.plan("[>] Arreglar", "[ ] Probar", "[ ] Rematar")
        work.edit("lista.txt", from: first, to: middle)
        work.edit("lista.txt", from: middle, to: last)
        work.edit("nuevo.py", from: "NEW", to: try files.keep("x = 1\n"))
        work.edit("viejo.py", from: String(repeating: "0", count: 64), to: "DELETED")
        work.plan("[x] Arreglar", "[>] Probar", "[ ] Rematar")
        work.edit("lista.txt", from: last, to: first)
        let details = work.path.steps.map { StepDetail($0, in: work.timeline.items, copies: files.copies) }
        XCTAssertEqual(details[0].files.map(\.name), ["lista.txt", "nuevo.py", "viejo.py"])
        XCTAssertEqual(details[0].files.map(\.edits), [2, 1, 1])
        XCTAssertEqual(details[0].files[0].diff?.lines.filter { $0.kind != .context }.map(\.text), ["@@ -1,3 +1,4 @@", "+cuatro"])
        XCTAssertTrue(details[0].files[1].isNew)
        XCTAssertTrue(details[0].files[2].isDeleted)
        XCTAssertNil(details[0].files[2].diff, "sin su versión de antes no se inventa nada")
        XCTAssertEqual([details[0].added, details[0].removed], [2, 0])
        XCTAssertEqual([details[1].added, details[1].removed], [0, 1])
        // Al final, `lista.txt` quedó como estaba.
        let outcome = StepDetail.outcome(of: work.timeline.items, copies: files.copies)
        XCTAssertEqual(outcome.map(\.edits), [3, 1, 1])
        XCTAssertEqual(outcome[0].diff?.lines, [])
    }

    func testItsOwnScriptsDoNotCountAsChanges() throws {
        let files = try Kept(), script = "/private/tmp/alfalfa-tmp-abc/probar.py"
        var work = RecordedWork()
        work.plan("[>] Medir", "[ ] Probar")
        work.edit(script, from: "NEW", to: try files.keep("a\nb\nc\n"))
        work.edit("carrito.py", from: try files.keep("x\n"), to: try files.keep("y\n"))
        let detail = StepDetail(work.path.steps[0], in: work.timeline.items, copies: files.copies)
        XCTAssertEqual(detail.files.map(\.isTemporary), [true, false])
        XCTAssertEqual([detail.added, detail.removed], [1, 1])
        // Su ruta es larguísima y no dice nada: se ve con su nombre.
        XCTAssertEqual(detail.files[0].shownDiff?.path, "probar.py")
        XCTAssertEqual(detail.files[1].shownDiff?.path, "carrito.py")
    }

    func testAFileWithKeysIsNotShown() throws {
        let files = try Kept()
        var work = RecordedWork()
        work.plan("[>] Configurar", "[ ] Probar")
        work.edit(".env", from: "NEW", to: try files.keep("CLAVE=abc\n"))
        let file = StepDetail(work.path.steps[0], in: work.timeline.items, copies: files.copies).files.first
        XCTAssertEqual(file?.diff?.added, 1)
        XCTAssertEqual(file?.diff?.lines.map(\.text), [PrivateFile.notice])
    }

    func testTheLastVersionCanStillBeInTheProject() throws {
        let files = try Kept()
        let before = try files.keep("uno\n"), after = "uno\ndos\n"
        let url = files.project.appendingPathComponent("lista.txt")
        try Data(after.utf8).write(to: url)
        XCTAssertEqual(files.copies.text(Kept.mark(after), of: "lista.txt"), after)
        XCTAssertEqual(files.copies.text(before, of: "lista.txt"), "uno\n")
        try Data("otra cosa".utf8).write(to: url)
        XCTAssertNil(files.copies.text(Kept.mark(after), of: "lista.txt"), "ya no es esa versión")
        XCTAssertNil(files.copies.text("../../../../etc/passwd", of: "lista.txt"))
    }
}

/// Una carpeta de sesión con copias, como las deja el motor.
private struct Kept {
    let project: URL
    let copies: SessionCopies
    private let folder: URL

    init() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("recorrido-" + UUID().uuidString)
        project = home.appendingPathComponent("proyecto")
        folder = home.appendingPathComponent("sesiones/abc/native/abc")
        for url in [project, folder] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        copies = SessionCopies(sessionID: "abc", project: project.path, home: home)
    }

    func keep(_ text: String) throws -> String {
        let url = folder.appendingPathComponent("before-" + Self.mark(text))
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return Self.mark(text)
    }

    static func mark(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
