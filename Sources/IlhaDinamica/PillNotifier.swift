import SwiftUI

/// Fila simples de notificações transitórias — mostra uma de cada vez na pílula por
/// alguns segundos, alimentada por eventos reais do sistema (mídia, volume, bateria).
@MainActor
final class PillNotifier {
    static let shared = PillNotifier()
    private init() {}

    private var fila: [PillNotification] = []
    private var mostrandoAgora = false

    func mostrar(icone: String, titulo: String, subtitulo: String? = nil) {
        let notificacao = PillNotification(icone: icone, titulo: titulo, subtitulo: subtitulo)
        fila.append(notificacao)
        processarFila()
    }

    private func processarFila() {
        guard !mostrandoAgora, !fila.isEmpty else { return }
        mostrandoAgora = true
        let notificacao = fila.removeFirst()

        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
            PillState.shared.notificacaoAtual = notificacao
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                PillState.shared.notificacaoAtual = nil
            }
            self?.mostrandoAgora = false
            self?.processarFila()
        }
    }
}
