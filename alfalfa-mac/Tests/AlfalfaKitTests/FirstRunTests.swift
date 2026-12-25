@testable import AlfalfaKit
import XCTest

/// La primera vez: con qué se puede empezar y cuándo hay que elegir modelo antes de encargar nada.
final class FirstRunTests: XCTestCase {
    private let usual = "deepseek-v4.1-flash:cloud"
    private let key = MissingKey(variable: "OPENROUTER_API_KEY", url: nil, text: "Falta la clave de OpenRouter.")

    // MARK: - Lo que dice el motor

    func testTheEngineSaysWhatIsAlreadyHere() {
        let answer = decode(#""sin_proveedor":true,"modelo":null,"opciones":["#
            + #"{"id":"claude-code","nombre":"Claude Code","estado":"listo","modelo":"claude-code/default"},"#
            + #"{"id":"ollama","nombre":"Ollama","estado":"cerrado","modelo":null},"#
            + #"{"id":"chatgpt","nombre":"Plan de ChatGPT","estado":"conectar"},"#
            + #"{"id":"nuevo","nombre":"Otro","estado":"algo-que-no-conozco"},"#
            + #"{"id":"roto","nombre":"Listo sin modelo","estado":"listo"}]"#)
        XCTAssertEqual(answer?.needed, true)
        XCTAssertEqual(answer?.options, [
            StartOption(id: "claude-code", name: "Claude Code", state: .ready, model: "claude-code/default"),
            StartOption(id: "ollama", name: "Ollama", state: .closed),
            StartOption(id: "chatgpt", name: "Plan de ChatGPT", state: .connects)
        ])
    }

    func testWithAUsableModelNothingIsNeeded() {
        let answer = decode(#""sin_proveedor":false,"modelo":"openai/gpt-6-luna","opciones":[]"#)
        XCTAssertEqual(answer?.needed, false)
        XCTAssertEqual(answer?.model, "openai/gpt-6-luna")
    }

    /// Hay proveedor (Ollama instalado), pero cerrado: antes esto no era la primera vez y el encargo fallaba.
    func testAProviderThatCannotStartAlsoNeedsAChoice() {
        XCTAssertEqual(decode(#""sin_proveedor":false,"modelo":null,"opciones":[]"#)?.needed, true)
    }

    func testAnOlderEngineOnlySaysWhetherThereIsAProvider() {
        XCTAssertEqual(decode(#""sin_proveedor":true"#)?.needed, true)
        XCTAssertEqual(decode(#""sin_proveedor":false"#)?.needed, false)
    }

    func testTheFreeOfferIsTheOneThatNeedsNoKey() {
        let free = "openrouter/nvidia/nemotron:free"
        let answer = FirstRun(needed: true, notice: "Gratis: puede usar tus datos para entrenar", providers: [
            FirstRunProvider(id: "nvidia", name: "NVIDIA", connects: false, recommended: "nvidia/x"),
            FirstRunProvider(id: "openrouter", name: "OpenRouter", connects: true, recommended: free,
                             models: ["openrouter/otro", free], labels: ["Otro (free)", "Nemotron (free)"])
        ])
        XCTAssertEqual(answer.freeInOneClick?.id, "openrouter")
        XCTAssertEqual(answer.freeInOneClick?.recommendedLabel, "Nemotron")
        XCTAssertEqual(answer.dataNotice, "Puede usar tus datos para entrenar")
        XCTAssertNil(FirstRunProvider(id: "x", name: "X", connects: true, recommended: "x/no-listado").recommendedLabel)
        XCTAssertNil(FirstRun(needed: true, notice: "", providers: []).freeInOneClick)
    }

    // MARK: - Con qué se empieza

    func testAModelIsReadyWhenListedAndItsKeyIsThere() {
        let index = ModelIndex([ModelInfo(name: "claude-code/opus", provider: "claude-code"),
                                ModelInfo(name: "openrouter/x:free", provider: "openrouter", missingKey: key)])
        XCTAssertTrue(index.isReady("claude-code/opus"))
        XCTAssertFalse(index.isReady("openrouter/x:free"))
        XCTAssertFalse(index.isReady(usual))
    }

    func testAskingOnlyWhenNothingWorks() {
        let none = FirstRun(needed: true, notice: "", providers: [])
        XCTAssertTrue(StartingModel.isMissing(usual, firstRun: none, in: ModelIndex()))
        // Eligió uno que funciona, aunque el de siempre no: no se le pregunta nada.
        let index = ModelIndex([ModelInfo(name: "gemma4:12b")])
        XCTAssertFalse(StartingModel.isMissing("gemma4:12b", firstRun: none, in: index))
        XCTAssertFalse(StartingModel.isMissing(usual, firstRun: nil, in: ModelIndex()), "sin respuesta no se estorba")
        let fine = FirstRun(needed: false, model: usual, notice: "", providers: [])
        XCTAssertFalse(StartingModel.isMissing(usual, firstRun: fine, in: ModelIndex()))
    }

    func testAKeySavedElsewhereDecidesTheModel() {
        let offered = "openai/gpt-6-luna"
        func settled(chosen: Bool, _ models: [ModelInfo] = []) -> String {
            StartingModel.settled(current: usual, chosen: chosen, offered: offered, in: ModelIndex(models))
        }
        XCTAssertEqual(settled(chosen: false), offered)
        XCTAssertEqual(settled(chosen: true), usual, "lo que eligió la persona manda")
        XCTAssertEqual(settled(chosen: false, [ModelInfo(name: usual)]), usual, "si el de siempre funciona, se queda")
        XCTAssertEqual(StartingModel.settled(current: usual, chosen: false, offered: nil, in: ModelIndex()), usual)
    }

    func testWhoAlreadyWorkedWithOllamaSeesItFirst() {
        let options = [StartOption(id: "claude-code", name: "Claude Code", state: .ready, model: "claude-code/default"),
                       StartOption(id: "ollama", name: "Ollama", state: .closed)]
        XCTAssertEqual(StartOption.ordered(options, returning: false).map(\.id), ["claude-code", "ollama"])
        XCTAssertEqual(StartOption.ordered(options, returning: true).map(\.id), ["ollama", "claude-code"])
    }

    // MARK: - Propiedades privadas

    // MARK: - Métodos privados

    private func decode(_ fields: String) -> FirstRun? {
        let line = #"{"version":2,"tipo":"primera_vez","aviso":"x","proveedores":[],"# + fields + "}"
        guard case let .firstRun(answer)? = AlfalfaMessage.decode(line: line) else { return nil }
        return answer
    }
}
