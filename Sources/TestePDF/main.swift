import AppKit
import WebKit
import NucleoVoz

// Prova que a ata sai PAGINADA em folhas carta, e não como um rolo contínuo.
//
// A regressão que este teste existe para travar é silenciosa: `createPDF` nunca
// perde conteúdo, só devolve tudo numa página de 816x2209 pt. Ninguém percebe
// olhando o arquivo — só reparando que o visualizador diz "1 página" sempre.

setvbuf(stdout, nil, _IONBF, 0)
var falhas = 0
@MainActor func conferir(_ titulo: String, _ condicao: Bool, _ detalhe: String = "") {
    print(condicao ? "  ✓ \(titulo)" : "  ✗ \(titulo)  \(detalhe)")
    if !condicao { falhas += 1 }
}

/// Lê as páginas direto do PDF, sem depender de biblioteca de terceiros.
func paginasDoPDF(_ dados: Data) -> [(largura: Double, altura: Double)] {
    guard let doc = PDFDocumentLeve(dados) else { return [] }
    return doc.paginas
}

struct PDFDocumentLeve {
    let paginas: [(largura: Double, altura: Double)]
    init?(_ dados: Data) {
        guard let provider = CGDataProvider(data: dados as CFData),
              let doc = CGPDFDocument(provider) else { return nil }
        var fora: [(Double, Double)] = []
        for i in 1...max(doc.numberOfPages, 1) {
            guard let p = doc.page(at: i) else { continue }
            let r = p.getBoxRect(.mediaBox)
            fora.append((Double(r.width), Double(r.height)))
        }
        paginas = fora
    }
}

func html(paragrafos: Int) -> String {
    let corpo = (1...paragrafos).map {
        "<h2>Assunto \($0)</h2><p>" + String(repeating:
            "Texto de teste para ocupar espaço na folha e forçar a quebra de página. ",
            count: 12) + "</p>"
    }.joined()
    return "<!DOCTYPE html><html><head><meta charset='utf-8'></head><body>\(corpo)</body></html>"
}

@MainActor func gerar(_ conteudo: String) async -> Data? {
    try? await PDFGenerator.gerar(htmlDoResumo: conteudo)
}

// O WebKit e a impressão precisam da thread principal e de um run loop vivo.
// Bloquear a main com semáforo trava tudo — por isso o teste roda o run loop e
// o encerra quando termina.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

Task { @MainActor in
    print("ATA EM PDF — ⚠ precisa sair paginada em folhas carta")

    // 1. documento longo: tem de virar várias folhas
    if let longo = await gerar(html(paragrafos: 14)) {
        let p = paginasDoPDF(longo)
        conferir("documento longo gera 3 folhas ou mais", p.count >= 3,
                 "saiu com \(p.count)")
        let carta = p.allSatisfy { abs($0.largura - 612) < 2 && abs($0.altura - 792) < 2 }
        conferir("toda folha é tamanho carta (612x792)", carta,
                 "medidas: \(p.prefix(3))")
        conferir("nenhuma folha é um rolo contínuo",
                 p.allSatisfy { $0.altura < 900 },
                 "a mais alta tem \(p.map(\.altura).max() ?? 0) pt")
    } else {
        conferir("documento longo gerou PDF", false, "a geração falhou")
        falhas += 2
    }

    // 2. documento curto: paginar não pode inflar
    if let curto = await gerar(html(paragrafos: 1)) {
        let p = paginasDoPDF(curto)
        conferir("documento curto continua em 1 folha", p.count == 1,
                 "saiu com \(p.count)")
    } else {
        conferir("documento curto gerou PDF", false, "a geração falhou")
    }

    print("\n" + String(repeating: "─", count: 60))
    if falhas == 0 {
        print("✓ Ata em PDF: paginação correta")
    } else {
        print("✗ Ata em PDF: \(falhas) problema(s)")
    }
    exit(falhas == 0 ? 0 : 1)
}
app.run()
