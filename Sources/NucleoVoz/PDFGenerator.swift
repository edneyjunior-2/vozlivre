import WebKit
import PDFKit
import AppKit

public enum PDFGeneratorError: Error, CustomStringConvertible {
    case falhouRenderizacao(String)
    case falhouExportacao(String)

    public var description: String {
        switch self {
        case .falhouRenderizacao(let m): return "Falha ao renderizar o resumo: \(m)"
        case .falhouExportacao(let m):   return "Falha ao exportar PDF: \(m)"
        }
    }
}

/// Converte o HTML do resumo (gerado pela IA, possivelmente com diagrama mermaid) em PDF,
/// usando um WKWebView invisível — sem depender de nenhuma ferramenta externa.
@MainActor
public final class PDFGenerator: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuacaoNavegacao: CheckedContinuation<Void, Error>?

    public static func gerar(htmlDoResumo: String) async throws -> Data {
        let gerador = PDFGenerator()
        return try await gerador.executar(html: htmlDoResumo)
    }

    private func executar(html: String) async throws -> Data {
        let htmlCompleto = Self.envolverComMermaid(HTMLSanitizer.garantirDocumentoCompleto(html))

        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: Self.larguraCarta, height: Self.alturaCarta))
        view.navigationDelegate = self
        webView = view

        do {
            try await withCheckedThrowingContinuation { (continuacao: CheckedContinuation<Void, Error>) in
                self.continuacaoNavegacao = continuacao
                view.loadHTMLString(htmlCompleto, baseURL: Bundle.main.resourceURL)
            }
        } catch {
            throw PDFGeneratorError.falhouRenderizacao(error.localizedDescription)
        }

        // Dá tempo do mermaid renderizar os diagramas (é assíncrono e não tem um
        // sinal simples de "terminei" que dê pra esperar de forma confiável).
        try? await Task.sleep(nanoseconds: 900_000_000)

        return try await Self.recortarEmFolhas(view)
    }

    /// Papel carta em pontos de PDF. O WebKit trata 1 px de CSS como 1 pt aqui,
    /// então renderizar nessa largura faz a folha sair no tamanho certo.
    static let larguraCarta = 612.0
    static let alturaCarta = 792.0

    /// Recorta o conteúdo em folhas de papel carta e remonta num único PDF.
    ///
    /// `createPDF` sem recorte devolve UMA página do tamanho do conteúdo inteiro:
    /// nada se perde, mas uma ata de três páginas vira um rolo de 612x2200 pt que
    /// todo visualizador mostra como "1 página". Foi o que aconteceu com as atas
    /// de 07/10 e 27/10. O caminho de impressão do AppKit paginaria respeitando o
    /// CSS, mas trava: ele roda um run loop aninhado na mesma thread de que o
    /// WebKit precisa. Então recortamos à mão.
    private static func recortarEmFolhas(_ view: WKWebView) async throws -> Data {
        let alturaTotal = await alturaDoConteudo(view)
        let folhas = max(1, Int(ceil(alturaTotal / alturaCarta)))

        // A view precisa ser alta o bastante para o WebKit ter desenhado tudo
        // antes de recortarmos faixas que estão abaixo da dobra.
        view.frame = NSRect(x: 0, y: 0, width: larguraCarta,
                            height: max(alturaCarta, alturaTotal))
        try? await Task.sleep(nanoseconds: 250_000_000)

        let documento = PDFDocument()
        for i in 0..<folhas {
            let recorte = CGRect(x: 0, y: Double(i) * alturaCarta,
                                 width: larguraCarta, height: alturaCarta)
            let configuracao = WKPDFConfiguration()
            configuracao.rect = recorte
            let dados: Data = try await withCheckedThrowingContinuation { continuacao in
                view.createPDF(configuration: configuracao) { resultado in
                    switch resultado {
                    case .success(let d): continuacao.resume(returning: d)
                    case .failure(let e):
                        continuacao.resume(throwing:
                            PDFGeneratorError.falhouExportacao(e.localizedDescription))
                    }
                }
            }
            if let folha = PDFDocument(data: dados)?.page(at: 0) {
                documento.insert(folha, at: documento.pageCount)
            }
        }

        guard documento.pageCount > 0, let dados = documento.dataRepresentation() else {
            throw PDFGeneratorError.falhouExportacao("a ata saiu sem nenhuma folha")
        }
        return dados
    }

    private static func alturaDoConteudo(_ view: WKWebView) async -> Double {
        let script = """
        Math.max(document.body.scrollHeight, document.documentElement.scrollHeight,
                 document.body.offsetHeight, document.documentElement.offsetHeight)
        """
        let valor = try? await view.evaluateJavaScript(script)
        return (valor as? Double) ?? (valor as? NSNumber)?.doubleValue ?? alturaCarta
    }

    public nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.continuacaoNavegacao?.resume()
            self.continuacaoNavegacao = nil
        }
    }

    public nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.continuacaoNavegacao?.resume(throwing: error)
            self.continuacaoNavegacao = nil
        }
    }

    public nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.continuacaoNavegacao?.resume(throwing: error)
            self.continuacaoNavegacao = nil
        }
    }

    private static func envolverComMermaid(_ htmlDoResumo: String) -> String {
        let script = """
        <script src="mermaid.min.js"></script>
        <script>
          if (window.mermaid) { mermaid.initialize({ startOnLoad: true, theme: 'neutral' }); }
        </script>
        """
        var html = htmlDoResumo
        if html.contains("</head>") {
            html = html.replacingOccurrences(of: "</head>", with: Self.cssDeImpressao + "</head>")
        } else {
            html = Self.cssDeImpressao + html
        }
        if html.contains("</body>") {
            return html.replacingOccurrences(of: "</body>", with: script + "</body>")
        }
        return html + script
    }

    /// Entra DEPOIS do CSS que o modelo escreveu, para vencer no desempate.
    ///
    /// Agora que a ata é impressa em folhas de verdade, ela precisa quebrar em
    /// lugares que façam sentido: título não fica sozinho no pé da página, item
    /// de lista não é partido ao meio, e o diagrama não nasce cortado entre duas
    /// folhas. Sem isso, paginar deixa o documento pior do que o rolo contínuo.
    private static let cssDeImpressao = """
    <style>
      @page { size: letter; margin: 0; }
      body { padding: 0 !important; }
      h1, h2, h3 { break-after: avoid-page; page-break-after: avoid; }
      li, p, tr { break-inside: avoid-page; page-break-inside: avoid; }
      pre.mermaid, svg, table, figure { break-inside: avoid-page; page-break-inside: avoid; }
      h2 { margin-top: 1.4em; }
    </style>
    """
}

/// Garante que o conteúdo vira um documento HTML válido, mesmo que o modelo (principalmente
/// o local, menor) não siga a instrução à risca e devolva texto solto.
public enum HTMLSanitizer {
    public static func garantirDocumentoCompleto(_ conteudo: String) -> String {
        let aparado = conteudo
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```html", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if aparado.lowercased().contains("<html") {
            return aparado
        }

        let escapado = aparado
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><style>
        body { font-family: -apple-system, sans-serif; padding: 40px; line-height: 1.6; color: #1a1a1a; }
        </style></head><body><pre style="white-space: pre-wrap; font-family: inherit;">\(escapado)</pre></body></html>
        """
    }
}
