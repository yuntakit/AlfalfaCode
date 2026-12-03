import Foundation

/// El script que ejecuta la orden de un permiso (`guion`): lo aprobado es esta versión, no su ruta.
public struct ScriptDetail: Equatable, Sendable {
    public var path: String
    public var sha256: String?
    public var text: String
    public var truncated: Bool
    /// Diferencias con la última versión aprobada, si la hubo y cambió.
    public var diff: String?
    /// Es la misma versión que ya se aprobó, o cambió desde entonces.
    public var alreadyApproved: Bool
    public var changed: Bool
    /// No se pudo leer: entonces no se ofrece aprobarlo para la sesión.
    public var error: String?
    public var note: String?

    init?(object value: Any?) {
        guard let object = value as? [String: Any], let path = object["ruta"] as? String else { return nil }
        self.path = path
        sha256 = object["sha256"] as? String
        text = object["texto"] as? String ?? ""
        truncated = object["recortado"] as? Bool ?? false
        diff = (object["diff"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        alreadyApproved = object["ya_aprobado"] as? Bool ?? false
        changed = object["sha256_anterior"] is String
        error = object["error"] as? String
        note = object["aviso"] as? String
    }

    /// «compilar.zsh · SHA-256 1a2b3c4d5e6f · cambió desde que lo aprobaste».
    public var summary: String {
        var parts = [(path as NSString).lastPathComponent]
        if let error { parts.append("no se pudo leer: " + error) }
        if let sha256 { parts.append("SHA-256 " + sha256.prefix(12)) }
        if alreadyApproved { parts.append("la misma versión que aprobaste") }
        if changed { parts.append("cambió desde que lo aprobaste") }
        return parts.joined(separator: " · ")
    }
}

/// Qué quiere decir un «no» (`negativa`): el agente lo lee distinto.
public enum DenialKind: String, CaseIterable, Sendable {
    case final = "no"
    case later = "ahora_no"
    case change = "corregir"

    /// El valor de `payload.alfalfa.denial` en PACAI.
    var pacai: String {
        switch self {
        case .final: return "final"
        case .later: return "later"
        case .change: return "change"
        }
    }

    public var label: String {
        switch self {
        case .final: return "No"
        case .later: return "Ahora no"
        case .change: return "Sí, si cambias esto"
        }
    }
}

/// Algo concedido sólo en este encargo (`permisos_encargo`): se ve en el panel y se puede quitar.
public struct JobPermission: Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String

    init?(object: [String: Any]) {
        guard let id = object["id"] as? String, let text = object["texto"] as? String else { return nil }
        self.id = id
        self.text = text
    }
}
