import Foundation

/// Las sesiones que lanzó otro agente (Claude Code, Codex, un guion), juntas en un apartado de la barra lateral.
///
/// Un agente que usa AlfalfaCode abre una carpeta por encargo, y cada una salía como un proyecto de la persona
/// con una sola sesión. Aquí no estorban, y vuelven a su carpeta en cuanto la persona las continúa.
public enum AgentSessions {
    public static let name = "De otros agentes"

    /// El título del apartado: cuántas hay y, plegado, si alguna trabaja o espera una respuesta.
    public static func title(count: Int, working: Int, waiting: Int) -> String {
        var parts = ["\(name) (\(count))"]
        if waiting > 0 { parts.append(waiting == 1 ? "1 te espera" : "\(waiting) te esperan") }
        if working > 0 { parts.append("\(working) trabajando") }
        return parts.joined(separator: " · ")
    }

    /// Bajo el título de cada una: dónde trabajó y quién la lanzó.
    public static func caption(folder: String?, launchedBy: String) -> String {
        guard let folder, folder.hasPrefix("/") else { return launchedBy }
        return URL(fileURLWithPath: folder).lastPathComponent + " · " + launchedBy
    }

    /// Lo que dice la confirmación de «Archivar todas…».
    public static func archiveMessage(sessions: Int, running: Int) -> String {
        var text = sessions == 1 ? "Se archiva 1 sesión." : "Se archivan \(sessions) sesiones."
        if running > 0 {
            text += running == 1 ? " La que está trabajando se queda." : " Las \(running) que están trabajando se quedan."
        }
        return text + " Las recuperas con «Mostrar archivadas». Sus carpetas y archivos no se tocan."
    }
}
