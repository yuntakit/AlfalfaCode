@testable import AlfalfaKit
import XCTest

/// Cuándo compacta sola una sesión: Ahorro o un porcentaje de la ventana.
final class CompactionPointTests: XCTestCase {
    private let tier = PriceTier(from: 272_000, input: 2, output: 1.5, indicative: true)

    private func decode(_ line: String) throws -> AlfalfaMessage { try XCTUnwrap(AlfalfaMessage.decode(line: line)) }

    func testReadsWhatIsTyped() {
        XCTAssertEqual(CompactionPoint(argument: " Ahorro "), .saving)
        XCTAssertEqual(CompactionPoint(argument: "completo"), .percent(90))
        XCTAssertEqual(CompactionPoint(argument: "60"), .percent(60))
        XCTAssertEqual(CompactionPoint(argument: "60 %"), .percent(60))
        for text in ["", "19", "91", "-60", "60,5", "medio"] { XCTAssertNil(CompactionPoint(argument: text), text) }
        for point in [CompactionPoint.saving, .percent(60), .percent(90)] {
            XCTAssertEqual(CompactionPoint(argument: point.argument), point)
        }
    }

    func testTokensMatchTheEngine() {
        XCTAssertEqual(CompactionPoint.percent(60).tokens(limit: 872_000, tier: tier), 523_200)
        XCTAssertEqual(CompactionPoint.saving.tokens(limit: 872_000, tier: tier), 244_800)
        XCTAssertEqual(CompactionPoint.saving.tokens(limit: 200_000, tier: nil), 180_000)
    }

    func testMenuKeepsATypedPercentInPlace() {
        XCTAssertEqual(CompactionPoint.options(including: .saving).map(\.label),
                       ["Al 50 %", "Al 60 %", "Al 70 %", "Al 80 %", "Al 90 %"])
        XCTAssertEqual(CompactionPoint.options(including: .percent(65))[2], .percent(65))
        XCTAssertEqual(CompactionPoint.options(including: .percent(60)).count, 5)
    }

    func testCommandInBothProtocols() throws {
        func v2(_ point: CompactionPoint) throws -> NSDictionary {
            let data = try XCTUnwrap(point.command.line.data(using: .utf8))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        XCTAssertEqual(try v2(.percent(60)), ["tipo": "contexto", "modo": "completo", "compactar_al": 60])
        XCTAssertEqual(try v2(.percent(90)), ["tipo": "contexto", "modo": "completo"])
        XCTAssertEqual(try v2(.saving), ["tipo": "contexto", "modo": "ahorro"])
    }

    func testTimelineFollowsTheSession() throws {
        var timeline = Timeline()
        timeline.apply(try decode(#"{"version":2,"tipo":"contexto","tokens":9000,"limite":872000,"umbral":244800,"#
            + #""tarifa":{"desde":272000,"entrada":2,"salida":1.5,"modo":"ahorro","orientativa":true}}"#))
        XCTAssertEqual(timeline.compactionPoint, .saving)
        timeline.apply(try decode(#"{"version":2,"tipo":"sesion","id":"s","cwd":"/tmp","contexto":"completo","#
            + #""compactar_al":60}"#))
        XCTAssertEqual(timeline.compactionPoint, .percent(60))
        timeline.apply(try decode(#"{"version":2,"tipo":"sesion","id":"s","cwd":"/tmp","contexto":"completo"}"#))
        XCTAssertEqual(timeline.compactionPoint, .percent(90))
        // Un modelo sin tarifa: el evento sólo trae el porcentaje, y Ahorro es el máximo.
        var plain = Timeline()
        plain.apply(try decode(#"{"version":2,"tipo":"contexto","tokens":9000,"limite":200000,"umbral":180000}"#))
        XCTAssertEqual(plain.compactionPoint, .percent(90))
        plain.apply(try decode(#"{"version":2,"tipo":"contexto","tokens":9000,"limite":200000,"umbral":120000,"#
            + #""compactar_al":60}"#))
        XCTAssertEqual(plain.compactionPoint, .percent(60))
    }

    func testOnlyANewSessionReceivesTheDefault() {
        func arguments(resume: String?) -> [String] {
            Launcher.pacaiArguments(resume: resume, model: nil, effort: nil, readOnly: false, compaction: .percent(60))
        }
        let new = arguments(resume: nil)
        XCTAssertEqual(new.firstIndex(of: "--contexto").map { new[$0 + 1] }, "60%")
        XCTAssertFalse(arguments(resume: "abc").contains("--contexto"))
    }

    func testPreferenceIsStoredAndRemoved() throws {
        let name = "CompactionPointTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults: defaults)
        XCTAssertNil(preferences.compaction)
        preferences.compaction = .percent(65)
        XCTAssertEqual(preferences.compaction, .percent(65))
        preferences.compaction = nil
        XCTAssertNil(preferences.compaction)
    }
}
