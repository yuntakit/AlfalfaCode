@testable import AlfalfaKit
import XCTest

/// «Cambios» enseña todo lo que aún no está en un commit, también lo que `git diff` no nombra.
final class NewFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("alfalfa-nuevos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try git("init", "-b", "principal")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    private func git(_ args: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + args
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, args.joined(separator: " "))
    }

    private func write(_ path: String, _ text: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    // MARK: - Pruebas

    func testNewStagedAndChangedFilesAllShow() async throws {
        try write("carrito.js", "uno\n")
        try git("add", "-A")
        try git("commit", "-m", "uno")
        try write("carrito.js", "dos\n")
        try write("preparado.js", "a\nb\n")
        try git("add", "preparado.js")
        try write("src/año nuevo.js", "x\ny\nz")
        let snapshot = await Workspace.snapshot(of: folder)
        XCTAssertEqual(snapshot.branch, "principal")
        XCTAssertEqual(snapshot.files.map(\.path), ["carrito.js", "preparado.js", "src/año nuevo.js"])
        XCTAssertEqual(snapshot.files.map(\.isNew), [false, true, true])
        XCTAssertEqual(snapshot.files.map(\.added), [1, 2, 3])
        XCTAssertEqual(snapshot.removed, 1)
        XCTAssertEqual(snapshot.files[2].lines.map(\.text), ["@@ -0,0 +1,3 @@", "+x", "+y", "+z"])
        // Desde una subcarpeta, lo mismo: los nombres van desde la raíz.
        let inside = await Workspace.snapshot(of: folder.appendingPathComponent("src"))
        XCTAssertEqual(inside, snapshot)
    }

    func testARepositoryWithoutCommitsShowsItsFiles() async throws {
        try write("a.txt", "a\n")
        try write("b.txt", "b\n")
        try git("add", "a.txt")
        let snapshot = await Workspace.snapshot(of: folder)
        XCTAssertEqual(snapshot.branch, "principal")
        XCTAssertEqual(snapshot.files.map(\.path), ["a.txt", "b.txt"])
        XCTAssertEqual(snapshot.added, 2)
    }

    func testIgnoredBinaryAndLargeFilesDoNotLeakTheirContents() async throws {
        try write(".gitignore", "ignorado.txt\n")
        try git("add", "-A")
        try git("commit", "-m", "uno")
        try write("ignorado.txt", "no\n")
        try write("imagen.bin", "a\u{0}b\n")
        try write("grande.txt", String(repeating: "una línea\n", count: 30_000))
        let files = await Workspace.snapshot(of: folder).files
        XCTAssertEqual(files.map(\.path), ["grande.txt", "imagen.bin"])
        XCTAssertTrue(files.allSatisfy { $0.isNew && $0.lines.isEmpty })
    }

    func testDependenciesDoNotBuryTheAgentsFiles() async throws {
        try write("node_modules/uno/index.js", "x\n")
        try write("paquetes/web/node_modules/dos/index.js", "x\n")
        try write("src/carrito.js", "x\n")
        let files = await Workspace.snapshot(of: folder).files
        XCTAssertEqual(files.map(\.path), ["src/carrito.js"])
    }

    func testKeysAreNamedButNotShown() async throws {
        try write(".env", "CLAVE=valor-de-prueba\n")
        try write(".env.example", "CLAVE=\n")
        try git("add", ".env")
        let files = await Workspace.snapshot(of: folder).files
        XCTAssertEqual(files.map(\.path), [".env", ".env.example"])
        XCTAssertFalse(files[0].lines.contains { $0.text.contains("valor-de-prueba") })
        XCTAssertEqual(files[1].lines.last?.text, "+CLAVE=")
    }

    func testWhichFilesKeepTheirContentsHidden() {
        for path in [".env", "api/.env.local", "certs/servidor.pem", "id_ed25519", ".npmrc", "AuthKey.p8"] {
            XCTAssertTrue(PrivateFile.matches(path), path)
        }
        for path in ["environment.ts", ".env.example", "llaves.md", "id_ed25519.pub", "src/env.swift"] {
            XCTAssertFalse(PrivateFile.matches(path), path)
        }
    }

    // MARK: - Nombres

    func testNamesWithSpacesAccentsAndQuotes() {
        let files = DiffParser.parse("""
        diff --git a/mi archivo.txt b/mi archivo.txt
        --- a/mi archivo.txt\t
        +++ b/mi archivo.txt\t
        @@ -1 +1 @@
        -a
        +b
        diff --git "a/con\\"comilla.txt" "b/con\\"comilla.txt"
        new file mode 100644
        @@ -0,0 +1 @@
        +c
        diff --git a/sub/y.txt b/sub/z con espacio.txt
        similarity index 100%
        rename from sub/y.txt
        rename to sub/z con espacio.txt
        """)
        XCTAssertEqual(files.map(\.path), ["mi archivo.txt", "con\"comilla.txt", "sub/z con espacio.txt"])
        XCTAssertEqual(files.map(\.isNew), [false, true, false])
        XCTAssertEqual(DiffParser.unquoted(#""a\303\261o\tx\\y""#), "año\tx\\y")
        XCTAssertEqual(DiffParser.unquoted("sin comillas"), "sin comillas")
    }

    func testWindowsLineEndingsAreSeparateLines() {
        let files = DiffParser.parse("diff --git a/a b/a\n@@ -1,2 +1,2 @@\n uno\r\n-dos\r\n+tres\r\n")
        XCTAssertEqual(files[0].added, 1)
        XCTAssertEqual(files[0].removed, 1)
        XCTAssertEqual(files[0].lines.map(\.text), ["@@ -1,2 +1,2 @@", " uno", "-dos", "+tres"])
    }

    func testOnlyASmallChangeStartsOpen() {
        func file(_ name: String, lines: Int) -> DiffFile {
            DiffFile(path: name, lines: (0..<lines).map { DiffLine(id: $0, kind: .added, text: "+a") })
        }
        XCTAssertTrue(DiffFile.startOpen([file("a", lines: 12), file("b", lines: 20)]))
        XCTAssertFalse(DiffFile.startOpen([file("a", lines: 41)]))
        XCTAssertFalse(DiffFile.startOpen((0..<9).map { file("\($0)", lines: 1) }), "de muchos, primero la lista")
    }
}
