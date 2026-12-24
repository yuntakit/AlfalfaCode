import Foundation

/// Qué hacer con el stdin de un proceso `alfalfa --stdio` cuando el usuario abandona su sesión.
public enum ReleaseAction: Equatable, Sendable {
    case closeNow
    case cancelAndClose
    case closeWhenParked
}

public enum ReleasePolicy {
    public static func onLeave(status: SessionStatus) -> ReleaseAction {
        if status.isParked { return .closeNow }
        return status == .waitingPermission ? .cancelAndClose : .closeWhenParked
    }

    /// Con la salida ya pedida y el turno en curso: qué hacer tras cada mensaje del proceso.
    /// Un permiso que llega después de abandonar la sesión nadie lo va a responder: se cancela y se cierra.
    public static func onUpdate(status: SessionStatus) -> ReleaseAction? {
        if status.isParked { return .closeNow }
        return status == .waitingPermission ? .cancelAndClose : nil
    }

    /// El proceso está libre: sin turno ni permiso en curso.
    public static func isParked(_ status: SessionStatus) -> Bool { status.isParked }
}
