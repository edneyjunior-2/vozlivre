import AppKit

/// Injeta o texto transcrito no campo em foco (AC7).
/// Estratégia: salva o clipboard atual → coloca o texto → simula Cmd+V via CGEvent
/// → restaura o clipboard original. Normaliza em NFC para acentos do português
/// (ã, ç, é, õ) saírem corretos.
@MainActor
enum TextInjector {

    static func inserir(_ texto: String) {
        var normalizado = texto.precomposedStringWithCanonicalMapping // NFC
        guard !normalizado.isEmpty else { return }

        // Ditados seguidos saíam colados ("frase um.Frase dois"): o motor devolve o
        // texto sem espaço nas pontas.
        if precisaEspacoAntes(de: normalizado) {
            normalizado = " " + normalizado
        }
        ultimaInsercao = (pid: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                          quando: Date(),
                          terminouEmEspaco: normalizado.last?.isWhitespace ?? false)

        let pasteboard = NSPasteboard.general

        // 1. Salva o conteúdo anterior (todos os itens/tipos).
        let backup = salvarPasteboard(pasteboard)

        let antes = pasteboard.changeCount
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

        // 5. Restaura o clipboard anterior depois que o Cmd+V foi consumido. Se nesse
        //    meio-tempo alguém copiou outra coisa (changeCount mudou), não mexe: o que
        //    está lá agora é mais novo que o backup.
        DispatchQueue.main.asyncAfter(deadline: .now() + atrasoRestauracao) {
            guard pasteboard.changeCount == contagemDoDitado else { return }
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

    /// Tempo para o app em foco ler o clipboard depois do Cmd+V. Com 0,25 s, apps
    /// lentos (Electron, navegador ocupado) chegavam a colar o conteúdo antigo.
    private static let atrasoRestauracao: TimeInterval = 0.6

    private static let marcasPassageiro: [NSPasteboard.PasteboardType] = [
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
    ]

    // MARK: Espaço entre ditados

    private static var ultimaInsercao: (pid: pid_t?, quando: Date, terminouEmEspaco: Bool)?

    /// Sem informação do cursor, só junta com espaço se o ditado anterior foi no
    /// mesmo app há pouco tempo — um campo novo, vazio, não deve ganhar espaço.
    private static let janelaContinuacao: TimeInterval = 20

    /// Pontuação que gruda na palavra anterior: não leva espaço antes.
    private static let grudaNaAnterior: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "…", "%"]
    /// Depois destes, a palavra seguinte também vem grudada.
    private static let abreGrupo: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘", "/", "@", "#"]

    private static func precisaEspacoAntes(de texto: String) -> Bool {
        if let primeiro = texto.first, grudaNaAnterior.contains(primeiro) { return false }

        // 1. O que está de fato antes do cursor, lido pela Acessibilidade.
        switch caractereAntesDoCursor() {
        case .inicioDoCampo:
            return false
        case .caractere(let c):
            return !(c.isWhitespace || abreGrupo.contains(c))
        case .desconhecido:
            break
        }

        // 2. Apps que não expõem o cursor (alguns Electron, terminais): continuação
        //    recente no mesmo app.
        guard let ultima = ultimaInsercao,
              !ultima.terminouEmEspaco,
              Date().timeIntervalSince(ultima.quando) < janelaContinuacao,
              let pid = ultima.pid,
              pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return false }
        return true
    }

    private enum AntesDoCursor {
        case inicioDoCampo
        case caractere(Character)
        case desconhecido
    }

    private static func caractereAntesDoCursor() -> AntesDoCursor {
        let sistema = AXUIElementCreateSystemWide()
        // Roda no main thread: um app travado não pode segurar o VozLivre (padrão ~6 s).
        AXUIElementSetMessagingTimeout(sistema, 0.25)
        var focoRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sistema, kAXFocusedUIElementAttribute as CFString, &focoRef) == .success,
              let focoRef, CFGetTypeID(focoRef) == AXUIElementGetTypeID()
        else { return .desconhecido }
        let foco = focoRef as! AXUIElement

        var faixaRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(foco, kAXSelectedTextRangeAttribute as CFString, &faixaRef) == .success,
              let faixaRef, CFGetTypeID(faixaRef) == AXValueGetTypeID()
        else { return .desconhecido }
        var faixa = CFRange()
        guard AXValueGetValue(faixaRef as! AXValue, .cfRange, &faixa) else { return .desconhecido }
        if faixa.location <= 0 { return .inicioDoCampo }

        var anterior = CFRange(location: faixa.location - 1, length: 1)
        guard let anteriorValor = AXValueCreate(.cfRange, &anterior) else { return .desconhecido }
        var textoRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(foco, kAXStringForRangeParameterizedAttribute as CFString,
                                                         anteriorValor, &textoRef) == .success,
              let s = textoRef as? String, let c = s.last
        else { return .desconhecido }
        return .caractere(c)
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
