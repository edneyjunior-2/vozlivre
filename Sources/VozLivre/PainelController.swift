import AppKit
import SwiftUI

/// Mostra o painel ancorado no ícone da barra de menu.
///
/// Substitui o antigo NSMenu de texto: o popover comporta abas, cartões e controles
/// que um menu não comporta, sem virar uma janela solta que atrapalha.
@MainActor
final class PainelController {

    /// Tamanho fixo, declarado dos dois lados (aqui e na view).
    ///
    /// Sem isso o popover abre com o tamanho padrão dele e só depois o SwiftUI impõe
    /// o seu — e o que já tinha sido pintado no meio do caminho fica sujo na tela,
    /// borrando o topo do painel.
    static let tamanho = NSSize(width: 340, height: 460)

    private let estado: EstadoDoApp
    private var popover: NSPopover?
    private var hospedeiro: NSHostingController<PainelPrincipal>?

    init(estado: EstadoDoApp) {
        self.estado = estado
    }

    var estaAberto: Bool { popover?.isShown ?? false }

    func alternar(ancoradoEm botao: NSStatusBarButton) {
        if estaAberto { fechar() } else { abrir(ancoradoEm: botao) }
    }

    func abrir(ancoradoEm botao: NSStatusBarButton) {
        estado.atualizarContagens()

        // Ativa ANTES de mostrar. Ativar depois força um novo ciclo de desenho com o
        // painel já visível, que era parte do borrão.
        NSApp.activate(ignoringOtherApps: true)

        let pop = popover ?? criarPopover()
        guard !pop.isShown else { return }
        pop.contentSize = Self.tamanho
        pop.show(relativeTo: botao.bounds, of: botao, preferredEdge: .minY)
    }

    func fechar() {
        popover?.performClose(nil)
    }

    /// O conteúdo é criado UMA vez e reaproveitado. Recriar a cada abertura fazia o
    /// popover remontar a hierarquia inteira em cima de uma janela já na tela.
    private func criarPopover() -> NSPopover {
        let host = NSHostingController(rootView: PainelPrincipal(estado: estado))
        host.view.frame = NSRect(origin: .zero, size: Self.tamanho)
        hospedeiro = host

        let p = NSPopover()
        p.behavior = .transient          // fecha ao clicar fora
        p.animates = false               // a animação piorava o artefato de desenho
        p.contentSize = Self.tamanho
        p.contentViewController = host
        popover = p
        return p
    }
}
