import AppKit
import Combine

/// Consome o stream do MediaRemoteBridge e expõe o estado atual pra SwiftUI (@Published).
@MainActor
final class MediaController: ObservableObject {
    static let shared = MediaController()

    @Published var titulo = ""
    @Published var artista = ""
    @Published var artwork: NSImage?
    @Published var tocando = false

    private var ultimoTitulo = ""

    private init() {
        MediaRemoteBridge.shared.iniciarStream { [weak self] info in
            Task { @MainActor in self?.atualizar(info) }
        }
    }

    private func atualizar(_ info: MediaInfo?) {
        guard let info, !info.titulo.isEmpty else {
            titulo = ""; artista = ""; artwork = nil; tocando = false
            return
        }
        let mudouFaixa = info.titulo != ultimoTitulo
        titulo = info.titulo
        artista = info.artista
        artwork = info.artwork
        tocando = info.tocando

        if mudouFaixa {
            ultimoTitulo = info.titulo
            PillNotifier.shared.mostrar(icone: "music.note", titulo: info.titulo, subtitulo: info.artista)
        }
    }

    func alternarPlayPause() { MediaRemoteBridge.shared.enviarComando(.togglePlayPause) }
    func proxima() { MediaRemoteBridge.shared.enviarComando(.nextTrack) }
    func anterior() { MediaRemoteBridge.shared.enviarComando(.previousTrack) }
}
