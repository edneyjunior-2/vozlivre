import AppKit

/// Injeta o texto transcrito no campo em foco (AC7).
/// Estratégia: salva o clipboard atual → coloca o texto → simula Cmd+V via CGEvent
/// → restaura o clipboard original. Normaliza em NFC para acentos do português
/// (ã, ç, é, õ) saírem corretos.
@MainActor
enum TextInjector {

    static func inserir(_ texto: String) {
        let normalizado = texto.precomposedStringWithCanonicalMapping // NFC
        guard !normalizado.isEmpty else { return }

        let pasteboard = NSPasteboard.general

        // 1. Salva o conteúdo anterior (todos os itens/tipos).
        let backup = salvarPasteboard(pasteboard)

        // 2. Coloca o texto ditado.
        let antes = pasteboard.changeCount
        pasteboard.clearContents()
        pasteboard.setString(normalizado, forType: .string)

        // 3. ESPERA a escrita propagar antes de colar.
        //
        // O pasteboard é compartilhado entre processos e a escrita não é instantânea
        // do ponto de vista de quem lê. Disparando o Cmd+V imediatamente, o app de
        // destino podia ler o conteúdo ANTERIOR ou um estado pela metade — o texto
        // saía truncado, embaralhado ou repetindo o ditado anterior.
        //
        // `changeCount` só incrementa quando a alteração está efetivamente publicada,
        // então esperar por ele é a confirmação correta — melhor que um delay fixo,
        // que ou é curto demais numa máquina ocupada ou lento demais no resto do tempo.
        aguardarPublicacao(pasteboard, apos: antes)

        // 4. Simula Cmd+V.
        colarViaCmdV()

        // 5. Só devolve o clipboard original depois que o destino teve tempo de ler.
        //    Antes eram 0,25s fixos, o que em app pesado (navegador, Electron) podia
        //    restaurar o conteúdo antigo no meio da colagem.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            restaurarPasteboard(pasteboard, itens: backup)
        }
    }

    /// Espera o pasteboard confirmar a publicação do novo conteúdo.
    ///
    /// Bloqueia por no máximo 200 ms — se passar disso, algo está muito errado e é
    /// melhor tentar colar mesmo assim do que travar o app.
    private static func aguardarPublicacao(_ pb: NSPasteboard, apos anterior: Int) {
        let limite = Date().addingTimeInterval(0.2)
        while pb.changeCount == anterior && Date() < limite {
            usleep(2_000)   // 2 ms
        }
        // Folga curta: o incremento do contador chega antes de o conteúdo estar
        // legível por outros processos em alguns casos.
        usleep(15_000)
    }

    private static func colarViaCmdV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(0x09) // tecla "V"
        let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: Backup/restauração do pasteboard (preserva tipos não-texto, ex.: imagem)

    private static func salvarPasteboard(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let itens = pb.pasteboardItems else { return [] }
        return itens.map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for tipo in item.types {
                if let data = item.data(forType: tipo) {
                    dict[tipo] = data
                }
            }
            return dict
        }
    }

    private static func restaurarPasteboard(_ pb: NSPasteboard, itens: [[NSPasteboard.PasteboardType: Data]]) {
        guard !itens.isEmpty else { return }
        pb.clearContents()
        let novos: [NSPasteboardItem] = itens.map { dict in
            let item = NSPasteboardItem()
            for (tipo, data) in dict {
                item.setData(data, forType: tipo)
            }
            return item
        }
        pb.writeObjects(novos)
    }
}
