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

        // 2. Coloca o texto ditado, só neste Mac (sem Universal Clipboard pros outros
        //    aparelhos) e marcado como passageiro/sigiloso, pra gerenciadores de
        //    clipboard não guardarem cada ditado no histórico.
        //    Convenção: http://nspasteboard.org
        _ = pasteboard.prepareForNewContents(with: .currentHostOnly)   // também limpa
        pasteboard.setString(normalizado, forType: .string)
        for marca in marcasPassageiro {
            pasteboard.setData(Data(), forType: marca)
        }
        let contagemDoDitado = pasteboard.changeCount

        // 3. Simula Cmd+V.
        colarViaCmdV()

        // 4. Restaura o clipboard anterior depois que o Cmd+V foi consumido. Se nesse
        //    meio-tempo alguém copiou outra coisa (changeCount mudou), não mexe: o que
        //    está lá agora é mais novo que o backup.
        DispatchQueue.main.asyncAfter(deadline: .now() + atrasoRestauracao) {
            guard pasteboard.changeCount == contagemDoDitado else { return }
            restaurarPasteboard(pasteboard, itens: backup)
        }
    }

    /// Tempo para o app em foco ler o clipboard depois do Cmd+V. Com 0,25 s, apps
    /// lentos (Electron, navegador ocupado) chegavam a colar o conteúdo antigo.
    private static let atrasoRestauracao: TimeInterval = 0.6

    private static let marcasPassageiro: [NSPasteboard.PasteboardType] = [
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
    ]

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
        // Clipboard estava vazio antes do ditado: volta a ficar vazio, em vez de o
        // texto ditado ficar lá pra sempre.
        pb.clearContents()
        guard !itens.isEmpty else { return }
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
