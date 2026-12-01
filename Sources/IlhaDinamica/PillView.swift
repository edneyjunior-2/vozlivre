import SwiftUI

/// A pílula em si: colapsada (só uma cápsula pequena) ou expandida (mostra mídia/notificação).
/// O tamanho da NSWindow que a hospeda é ajustado pelo PillWindowController pra sempre bater
/// exatamente com o tamanho visível aqui (evita ter que lidar com clique-através de área transparente).
struct PillView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var estado: PillState
    @EnvironmentObject var media: MediaController
    @EnvironmentObject var stats: SystemStatsController

    @State private var hoverTask: Task<Void, Never>?

    var corDeFundo: Color {
        settings.corPilula
    }

    var body: some View {
        Group {
            if let notificacao = estado.notificacaoAtual {
                notificacaoView(notificacao)
            } else if estado.expandida {
                expandidaView
            } else {
                colapsadaView
            }
        }
        .onHover { hovering in
            guard estado.notificacaoAtual == nil else { return }
            // Pequeno atraso amortece qualquer instabilidade residual da área de
            // rastreamento do mouse durante o redimensionamento da janela.
            hoverTask?.cancel()
            hoverTask = Task {
                try? await Task.sleep(nanoseconds: 90_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(settings.animacoesAtivas ? .spring(response: 0.35, dampingFraction: 0.75) : nil) {
                    estado.expandida = hovering
                }
            }
        }
    }

    // MARK: Estados visuais

    private var colapsadaView: some View {
        HStack(spacing: 6) {
            if media.tocando {
                Image(systemName: "music.note")
                    .font(.system(size: 11))
            }
            Circle()
                .fill(Color.white.opacity(0.85))
                .frame(width: 6, height: 6)
        }
        .frame(width: 130, height: 30)
        .background(corDeFundo, in: Capsule())
        .foregroundStyle(.white)
    }

    private var expandidaView: some View {
        conteudoExpandido
            .padding(14)
            .frame(width: 300, height: media.titulo.isEmpty ? 100 : 130)
            .background(corDeFundo, in: RoundedRectangle(cornerRadius: 22))
            .overlay(alignment: .topTrailing) { menuDaPilula }
    }

    /// Menu "•••" — Preferências e Sair, já que a pílula não tem ícone na barra de menu.
    private var menuDaPilula: some View {
        Menu {
            Button("Preferências…") { SettingsWindowController.shared.mostrar() }
            Divider()
            Button("Sair") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.55))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 22, height: 22)
        .padding(6)
    }

    private var conteudoExpandido: some View {
        VStack(spacing: 10) {
            if media.titulo.isEmpty {
                quadradinhosDeSistema
            } else {
                HStack(spacing: 12) {
                    if let artwork = media.artwork {
                        Image(nsImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.white.opacity(0.15))
                            .frame(width: 44, height: 44)
                            .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.6)))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(media.titulo)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(media.artista)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)

                    Spacer(minLength: 0)
                }

                HStack(spacing: 22) {
                    Button { media.anterior() } label: {
                        Image(systemName: "backward.fill")
                    }
                    Button { media.alternarPlayPause() } label: {
                        Image(systemName: media.tocando ? "pause.fill" : "play.fill")
                            .font(.system(size: 16))
                    }
                    Button { media.proxima() } label: {
                        Image(systemName: "forward.fill")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .font(.system(size: 13))
            }
        }
    }

    /// Mostrado quando não tem mídia tocando — uso de CPU, memória, disco e bateria.
    private var quadradinhosDeSistema: some View {
        HStack(spacing: 10) {
            quadradinho(icone: "cpu", titulo: "CPU", valor: "\(Int(stats.cpu))%")
            quadradinho(icone: "memorychip", titulo: "Memória", valor: "\(Int(stats.memoria))%")
            quadradinho(icone: "internaldrive", titulo: "Disco", valor: "\(Int(stats.disco))%")
            quadradinho(icone: iconeBateria, titulo: "Bateria", valor: "\(stats.bateria)%")
        }
    }

    private var iconeBateria: String {
        switch stats.bateria {
        case ..<20: return "battery.25"
        case ..<60: return "battery.50"
        case ..<95: return "battery.75"
        default: return "battery.100"
        }
    }

    private func quadradinho(icone: String, titulo: String, valor: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icone)
                .font(.system(size: 14))
            Text(valor)
                .font(.system(size: 12, weight: .semibold))
            Text(titulo)
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(width: 62, height: 62)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .foregroundStyle(.white)
    }

    private func notificacaoView(_ notificacao: PillNotification) -> some View {
        HStack(spacing: 10) {
            Image(systemName: notificacao.icone)
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 1) {
                Text(notificacao.titulo)
                    .font(.system(size: 12, weight: .semibold))
                if let subtitulo = notificacao.subtitulo {
                    Text(subtitulo)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(width: 260, height: 44)
        .background(corDeFundo, in: Capsule())
        .foregroundStyle(.white)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
