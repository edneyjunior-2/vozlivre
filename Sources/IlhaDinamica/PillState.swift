import Foundation

/// Estado compartilhado da pílula: se está expandida (mouse em cima) e a notificação
/// transitória sendo exibida no momento, se houver.
@MainActor
final class PillState: ObservableObject {
    static let shared = PillState()

    @Published var expandida = false
    @Published var notificacaoAtual: PillNotification?

    private init() {}
}

/// Uma notificação transitória (evento observado pelo sistema) mostrada na pílula.
struct PillNotification: Identifiable, Equatable {
    let id = UUID()
    let icone: String       // SF Symbol
    let titulo: String
    let subtitulo: String?
}
