import WebKit
import AppKit

enum PDFGeneratorError: Error, CustomStringConvertible {
    case falhouRenderizacao(String)
    case falhouExportacao(String)

    var description: String {
        switch self {
        case .falhouRenderizacao(let m): return "Falha ao renderizar o resumo: \(m)"
        case .falhouExportacao(let m):   return "Falha ao exportar PDF: \(m)"
        }
    }
}

/// Converte o HTML do resumo (gerado pela IA, possivelmente com diagrama mermaid) em PDF,
/// usando um WKWebView invisível — sem depender de nenhuma ferramenta externa.
@MainActor
final class PDFGenerator: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuacaoNavegacao: CheckedContinuation<Void, Error>?

    static func gerar(htmlDoResumo: String) async throws -> Data {
        let gerador = PDFGenerator()
        return try await gerador.executar(html: htmlDoResumo)
    }

    private func executar(html: String) async throws -> Data {
        let htmlCompleto = Self.envolverComMermaid(HTMLSanitizer.garantirDocumentoCompleto(html))

        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 816, height: 1056))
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

        return try await withCheckedThrowingContinuation { continuacao in
            view.createPDF(configuration: WKPDFConfiguration()) { resultado in
                switch resultado {
                case .success(let dados):
                    continuacao.resume(returning: dados)
                case .failure(let erro):
                    continuacao.resume(throwing: PDFGeneratorError.falhouExportacao(erro.localizedDescription))
                }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.continuacaoNavegacao?.resume()
            self.continuacaoNavegacao = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.continuacaoNavegacao?.resume(throwing: error)
            self.continuacaoNavegacao = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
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
        if htmlDoResumo.contains("</body>") {
            return htmlDoResumo.replacingOccurrences(of: "</body>", with: script + "</body>")
        }
        return htmlDoResumo + script
    }
}

/// Garante que o conteúdo vira um documento HTML válido, mesmo que o modelo (principalmente
/// o local, menor) não siga a instrução à risca e devolva texto solto.
enum HTMLSanitizer {
    static func garantirDocumentoCompleto(_ conteudo: String) -> String {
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
