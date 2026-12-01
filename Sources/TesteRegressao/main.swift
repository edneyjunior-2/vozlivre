// Suíte de regressão do motor de transcrição.
//
// Existe porque este projeto tem 5 mil linhas e nenhuma rede de proteção: toda
// regressão até hoje foi descoberta pelo usuário, em uso real — modelo de IA
// aposentado, microfone que parou de entregar áudio, botão que não fazia nada.
//
// Roda um conjunto fixo de áudios com o texto esperado e falha (código != 0) se a
// qualidade cair abaixo do limite conhecido. Serve como portão antes de instalar.
//
// uso: TesteRegressao <modelo.bin> <vad.bin> <pasta-dos-casos>

import Foundation
import AVFoundation
import CWhisper
import NucleoVoz

struct Caso {
    let arquivo: String
    let esperado: String
    let termosObrigatorios: [String]
}

let args = CommandLine.arguments
guard args.count == 4 else { print("uso: TesteRegressao <modelo> <vad> <pasta>"); exit(2) }
let (modeloPath, vadPath, pasta) = (args[1], args[2], args[3])

/// Limites do portão, calibrados por MEDIÇÃO (29/09/2026, large-v3 q5_0): o
/// conjunto atual fica em 3,5% de erro e 100% de termos. A margem cobre variação
/// normal entre execuções sem deixar passar uma piora de verdade.
let werMaximoAceitavel = 5.0
let acertoMinimoDeTermos = 95.0

/// Acima disto, um caso isolado é apenas destacado — não derruba o portão.
///
/// Numa frase de 11 palavras, UMA palavra trocada já dá 9%. Reprovar por isso
/// deixaria a suíte permanentemente vermelha, e suíte sempre vermelha é suíte que
/// ninguém olha. O que reprova é a média do conjunto e os termos obrigatórios.
let werDeAtencaoPorCaso = 8.0

// MARK: Casos

func carregarCasos() -> [Caso] {
    let url = URL(fileURLWithPath: "\(pasta)/casos.tsv")
    guard let texto = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return texto.split(separator: "\n").dropFirst().compactMap { linha in
        let campos = linha.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard campos.count >= 2 else { return nil }
        let termos = campos.count > 2 && !campos[2].isEmpty
            ? campos[2].split(separator: "|").map(String.init) : []
        return Caso(arquivo: campos[0], esperado: campos[1], termosObrigatorios: termos)
    }
}

// MARK: Comparação

func normalizar(_ s: String) -> [String] {
    let semAcento = s.folding(options: .diacriticInsensitive, locale: .current).lowercased()
    return semAcento.components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }
}

/// Distância de edição em palavras — a base da taxa de erro (WER).
func distancia(_ a: [String], _ b: [String]) -> Int {
    var anterior = Array(0...b.count)
    for (i, x) in a.enumerated() {
        var atual = [i + 1]
        for (j, y) in b.enumerated() {
            atual.append(min(anterior[j + 1] + 1, atual[j] + 1, anterior[j] + (x == y ? 0 : 1)))
        }
        anterior = atual
    }
    return anterior[b.count]
}

// MARK: Motor

var cp = whisper_context_default_params()
cp.use_gpu = true
cp.flash_attn = true
guard let ctx = whisper_init_from_file_with_params(modeloPath, cp) else {
    print("✗ modelo não carregou: \(modeloPath)"); exit(1)
}
defer { whisper_free(ctx) }

func amostras(de url: URL) throws -> [Float] {
    let arq = try AVAudioFile(forReading: url)
    let fmt = arq.processingFormat
    guard let entrada = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(arq.length))
    else { throw NSError(domain: "buffer", code: 1) }
    try arq.read(into: entrada)
    guard let destino = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                      channels: 1, interleaved: false),
          let conv = AVAudioConverter(from: fmt, to: destino),
          let saida = AVAudioPCMBuffer(pcmFormat: destino,
                                       frameCapacity: AVAudioFrameCount(Double(entrada.frameLength) * 16000 / fmt.sampleRate) + 1024)
    else { throw NSError(domain: "conv", code: 1) }
    var entregue = false
    _ = conv.convert(to: saida, error: nil) { _, st in
        if entregue { st.pointee = .endOfStream; return nil }
        entregue = true; st.pointee = .haveData; return entrada
    }
    guard let d = saida.floatChannelData else { throw NSError(domain: "saida", code: 1) }
    return Array(UnsafeBufferPointer(start: d[0], count: Int(saida.frameLength)))
}

/// O MESMO vocabulário que o app usa. Testar com uma lista própria daria
/// aprovação a uma configuração que não existe na prática.
let prompt = Vocabulario.prompt()

func transcrever(_ pcm: [Float]) -> String {
    var p = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH)
    p.print_realtime = false; p.print_progress = false
    p.print_timestamps = false; p.print_special = false
    p.translate = false; p.no_timestamps = true
    p.n_threads = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
    let lang = strdup("pt"), vad = strdup(vadPath), dica = strdup(prompt)
    defer { free(lang); free(vad); free(dica) }
    p.language = UnsafePointer(lang)
    p.initial_prompt = UnsafePointer(dica)
    p.vad = true
    p.vad_model_path = UnsafePointer(vad)
    var vp = whisper_vad_default_params(); vp.speech_pad_ms = 200
    p.vad_params = vp
    guard pcm.withUnsafeBufferPointer({ whisper_full(ctx, p, $0.baseAddress, Int32($0.count)) }) == 0
    else { return "" }
    var txt = ""
    for i in 0..<whisper_full_n_segments(ctx) {
        if let s = whisper_full_get_segment_text(ctx, i) { txt += String(cString: s) }
    }
    return txt.trimmingCharacters(in: .whitespacesAndNewlines)
}

// MARK: Execução

/// Erros já investigados e aceitos como limitação atual do modelo.
func carregarConhecidos() -> Set<String> {
    guard let texto = try? String(contentsOfFile: "\(pasta)/conhecidos.txt", encoding: .utf8)
    else { return [] }
    return Set(texto.split(separator: "\n")
        .filter { !$0.hasPrefix("#") && $0.contains("\t") }
        .map { $0.replacingOccurrences(of: "\t", with: "|") })
}
let conhecidos = carregarConhecidos()
var conhecidosQueSumiram = Set(conhecidos)

let casos = carregarCasos()
guard !casos.isEmpty else { print("✗ nenhum caso em \(pasta)/casos.tsv"); exit(2) }

print("SUÍTE DE REGRESSÃO — \(casos.count) casos")
print(String(repeating: "─", count: 68))

var erros = 0, palavras = 0
var termosOK = 0, termosTotal = 0
var falhas: [String] = []

for caso in casos {
    let url = URL(fileURLWithPath: "\(pasta)/\(caso.arquivo)")
    guard let pcm = try? amostras(de: url) else {
        falhas.append("\(caso.arquivo): não consegui ler o áudio")
        continue
    }
    let saida = transcrever(pcm)

    // Caso especial: silêncio deve produzir vazio, nunca frase inventada.
    if caso.esperado == "(vazio)" {
        if saida.isEmpty {
            print("  ✓ \(caso.arquivo)  silêncio → vazio")
        } else {
            print("  ✗ \(caso.arquivo)  silêncio ALUCINOU: \(saida.prefix(50))")
            falhas.append("\(caso.arquivo): alucinação em silêncio")
        }
        continue
    }

    let ref = normalizar(caso.esperado), hip = normalizar(saida)
    let d = distancia(ref, hip)
    erros += d; palavras += ref.count
    let werCaso = ref.isEmpty ? 0 : 100.0 * Double(d) / Double(ref.count)

    var faltando: [String] = []
    for termo in caso.termosObrigatorios {
        termosTotal += 1
        if saida.folding(options: .diacriticInsensitive, locale: .current).lowercased()
            .contains(termo.folding(options: .diacriticInsensitive, locale: .current).lowercased()) {
            termosOK += 1
        } else {
            faltando.append(termo)
        }
    }
    // Termo obrigatório ausente reprova sempre; erro alto num caso só avisa.
    let soConhecidos = !faltando.isEmpty
        && faltando.allSatisfy { conhecidos.contains("\(caso.arquivo)|\($0)") }
    let marca = !faltando.isEmpty ? (soConhecidos ? "◦" : "✗")
                                  : (werCaso > werDeAtencaoPorCaso ? "⚠" : "✓")
    print(String(format: "  %@ %@  erro %.0f%%%@", marca, caso.arquivo, werCaso,
                 faltando.isEmpty ? "" : "  faltou: \(faltando.joined(separator: ", "))"))
    // Mostra o texto quando algo saiu errado: saber QUE falhou sem saber o QUE
    // saiu obriga a repetir o teste à mão para descobrir.
    if !faltando.isEmpty || werCaso > werDeAtencaoPorCaso {
        print("      esperado: \(caso.esperado)")
        print("      saiu:     \(saida)")
    }
    // Separa o que já se sabia do que é novo. Só o novo reprova.
    var novos: [String] = []
    for termo in faltando {
        let chave = "\(caso.arquivo)|\(termo)"
        if conhecidos.contains(chave) {
            conhecidosQueSumiram.remove(chave)
        } else {
            novos.append(termo)
        }
    }
    if !novos.isEmpty {
        falhas.append("\(caso.arquivo): faltou \(novos.joined(separator: ", "))")
    }
}

let wer = palavras > 0 ? 100.0 * Double(erros) / Double(palavras) : 0
let acertoTermos = termosTotal > 0 ? 100.0 * Double(termosOK) / Double(termosTotal) : 100

print(String(repeating: "─", count: 68))
print(String(format: "TAXA DE ERRO GERAL: %.1f%%  (limite: %.1f%%)", wer, werMaximoAceitavel))
print(String(format: "TERMOS TÉCNICOS:    %.0f%%  (limite: %.0f%%)", acertoTermos, acertoMinimoDeTermos))

// Erro conhecido que parou de acontecer é boa notícia — mas precisa sair da lista,
// senão ela vira desculpa permanente para problemas já resolvidos.
if !conhecidosQueSumiram.isEmpty {
    print("\n✨ Estes erros conhecidos não aconteceram mais — remova de conhecidos.txt:")
    for c in conhecidosQueSumiram.sorted() { print("   · \(c.replacingOccurrences(of: "|", with: " → "))") }
}
if !conhecidos.isEmpty {
    print("(◦ = limitação conhecida, registrada em conhecidos.txt)")
}

if wer > werMaximoAceitavel || !falhas.isEmpty {
    print("\n✗ REGRESSÃO DETECTADA — não instale antes de investigar:")
    for f in falhas.prefix(10) { print("   · \(f)") }
    exit(1)
}
print("\n✓ tudo dentro do esperado")
