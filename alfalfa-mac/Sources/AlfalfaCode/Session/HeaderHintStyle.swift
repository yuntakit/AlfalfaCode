import SwiftUI

/// Un aviso de la cabecera de una sesión: su texto o, si no cabe, sólo el icono. El texto sigue en la ayuda y para
/// VoiceOver.
struct HeaderHintStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            Label(configuration).labelStyle(.iconOnly)
        } else {
            Label(configuration).labelStyle(.titleAndIcon)
        }
    }
}
