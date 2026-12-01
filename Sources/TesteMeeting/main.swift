// Teste de viabilidade do Meeting Mode.
//
// Responde às DUAS perguntas que decidem o produto:
//   1. O detector acerta quais falas são perguntas dirigidas a você?
//   2. A sugestão é útil — e quanto o briefing pré-carregado muda isso?
//
// Roda cada pergunta duas vezes, SEM e COM briefing, para a diferença ficar
// visível lado a lado. Também mede a latência real de cada etapa.
//
// uso: TesteMeeting <modelo.bin> <vad.bin> <pasta-reuniao> [briefing.md]
//      chave em ANTHROPIC_API_KEY (sem ela, mede só a parte local)

import Foundation
import AVFoundation
import CWhisper

let args = CommandLine.arguments
guard args.count >= 4 else {
    print("uso: TesteMeeting <modelo> <vad> <pasta-reuniao> [briefing.md]"); exit(2)
}
let (caminhoModelo, caminhoVAD, pasta) = (args[1], args[2], args[3])
let caminhoBriefing = args.count > 4 ? args[4] : nil
let briefing = caminhoBriefing.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }

/// Extrai do briefing os nomes próprios e termos que o Whisper erraria, para
/// entregá-los como dica antes de transcrever. É o mesmo mecanismo do ditado:
/// avisar o vocabulário de antemão evita que o modelo escreva foneticamente.
func vocabulario(de texto: String?) -> String {
    let base = "Reunião de trabalho em português do Brasil, com Edney, sobre o CRM Studio."
    guard let texto else { return base }
    var contagem: [String: Int] = [:]
    for palavra in texto.split(whereSeparator: { !$0.isLetter && $0 != "-" }) {
        let p = String(palavra)
        guard p.count > 3, let primeira = p.first, primeira.isUppercase else { continue }
        contagem[p, default: 0] += 1
    }
    let termos = contagem.filter { $0.value >= 3 }
        .sorted { $0.value > $1.value }
        .prefix(40)
        .map(\.key)
    guard !termos.isEmpty else { return base }
    // Limite de 224 tokens do Whisper: ~690 caracteres é o teto seguro.
    var frase = base + " Termos: "
    for t in termos where (frase.count + t.count + 2) < 660 { frase += t + ", " }
    return String(frase.dropLast(2)) + "."
}

let chave = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? ""
let temAPI = !chave.isEmpty

/// Silêncio que o detector precisa para concluir que a pessoa terminou de falar.
let esperaDoVAD: Double = 0.5

// MARK: Áudio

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

// MARK: Whisper residente

var cp = whisper_context_default_params()
cp.use_gpu = true; cp.flash_attn = true
guard let ctx = whisper_init_from_file_with_params(caminhoModelo, cp) else {
    print("ERRO: modelo não carregou"); exit(1)
}

let dicaDeVocabulario = vocabulario(de: briefing)

func transcrever(_ pcm: [Float]) -> (String, Double) {
    var p = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH)
    p.print_realtime = false; p.print_progress = false
    p.print_timestamps = false; p.print_special = false
    p.translate = false; p.no_timestamps = true
    p.n_threads = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
    let lang = strdup("pt"), vadPath = strdup(caminhoVAD)
    let dica = strdup(dicaDeVocabulario)
    defer { free(lang); free(vadPath); free(dica) }
    p.language = UnsafePointer(lang)
    p.initial_prompt = UnsafePointer(dica)
    p.vad = true
    p.vad_model_path = UnsafePointer(vadPath)
    var vp = whisper_vad_default_params(); vp.speech_pad_ms = 200
    p.vad_params = vp
    let ini = Date()
    let st = pcm.withUnsafeBufferPointer { whisper_full(ctx, p, $0.baseAddress, Int32($0.count)) }
    let dur = Date().timeIntervalSince(ini)
    guard st == 0 else { return ("<erro>", dur) }
    var txt = ""
    for i in 0..<whisper_full_n_segments(ctx) {
        if let s = whisper_full_get_segment_text(ctx, i) { txt += String(cString: s) }
    }
    return (txt.trimmingCharacters(in: .whitespacesAndNewlines), dur)
}

// MARK: Detector barato (o funil, sem gastar LLM)

/// Peneira de texto: só o que passa aqui iria para o classificador e, depois, à API.
/// De propósito é ingênua — o teste existe para revelar ONDE ela erra.
func pareceDirigidaAMim(_ t: String) -> Bool {
    let s = t.lowercased()
    let interroga = s.contains("?")
    let segundaPessoa = ["você", "voce", "vocês", "voces", "seu ", "sua ", "teu", "edney", "ednei"]
        .contains { s.contains($0) }
    let aberta = ["o que", "qual", "quais", "como", "quant", "quando", "por que", "me explica", "me fala"]
        .contains { s.contains($0) }
    return interroga && (segundaPessoa || aberta)
}

// MARK: LLM

let instrucaoBase = """
Você assiste o Edney durante uma reunião de trabalho. Ele é dono do CRM Studio, um \
SaaS de CRM para escritórios de advocacia. Quando perguntarem algo a ele, responda em \
UMA frase de no máximo 20 palavras, com o conteúdo que ele deve dizer — fatos e números \
concretos quando você os tiver. Se não souber, diga o que ele deve verificar. Nunca invente.
"""

func consultar(fala: String, comBriefing: Bool) -> (String, Double)? {
    var system: [[String: Any]] = [["type": "text", "text": instrucaoBase]]
    if comBriefing, let briefing {
        // cache_control: o briefing é cobrado uma vez e relido a 10% do preço nas
        // chamadas seguintes — é o que torna viável reenviá-lo a cada pergunta.
        system.append([
            "type": "text",
            "text": "Material de apoio sobre a empresa e o produto:\n\n" + briefing,
            "cache_control": ["type": "ephemeral"]
        ])
    }
    let corpo: [String: Any] = [
        "model": "claude-haiku-4-5-20251001",
        "max_tokens": 100,
        "system": system,
        "messages": [["role": "user", "content": "Alguém na reunião disse: \"\(fala)\""]]
    ]
    guard let dados = try? JSONSerialization.data(withJSONObject: corpo) else { return nil }
    var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
    req.httpMethod = "POST"
    req.setValue(chave, forHTTPHeaderField: "x-api-key")
    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    req.setValue("application/json", forHTTPHeaderField: "content-type")
    req.httpBody = dados

    let sem = DispatchSemaphore(value: 0)
    var saida = ""; var dur: Double = 0
    let ini = Date()
    URLSession.shared.dataTask(with: req) { d, _, _ in
        defer { sem.signal() }
        dur = Date().timeIntervalSince(ini)
        guard let d, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        if let erro = o["error"] as? [String: Any] {
            saida = "ERRO: \(erro["message"] as? String ?? "?")"; return
        }
        if let c = o["content"] as? [[String: Any]] {
            saida = c.compactMap { $0["text"] as? String }.joined()
        }
    }.resume()
    sem.wait()
    return (saida.trimmingCharacters(in: .whitespacesAndNewlines), dur)
}

// MARK: Execução

let gabarito = (try? String(contentsOfFile: "\(pasta)/gabarito.txt", encoding: .utf8))?
    .split(separator: "\n").map { $0.split(separator: "|", maxSplits: 1).map(String.init) } ?? []
let wavs = ((try? FileManager.default.contentsOfDirectory(atPath: pasta)) ?? [])
    .filter { $0.hasSuffix(".wav") }.sorted()
guard wavs.count == gabarito.count else {
    print("ERRO: \(wavs.count) áudios para \(gabarito.count) linhas de gabarito"); exit(1)
}

print(String(repeating: "═", count: 78))
print("TESTE DE VIABILIDADE — MEETING MODE")
print("briefing: \(briefing.map { "\($0.count / 1024) KB (~\($0.count / 4000) mil tokens)" } ?? "nenhum")")
print("vocabulário extraído: \(dicaDeVocabulario.prefix(150))…")
print("API: \(temAPI ? "ativa" : "desligada (só parte local)")")
print(String(repeating: "═", count: 78))

var vp = 0, fp = 0, fn = 0, vn = 0
var tempos: [Double] = []
var comparacoes: [(String, String, String)] = []

for (i, nome) in wavs.enumerated() {
    guard let pcm = try? amostras(de: URL(fileURLWithPath: "\(pasta)/\(nome)")) else { continue }
    let (texto, tTrans) = transcrever(pcm)
    let esperado = gabarito[i][0] == "PERGUNTA"
    let detectado = pareceDirigidaAMim(texto)

    switch (esperado, detectado) {
    case (true, true): vp += 1
    case (false, true): fp += 1
    case (true, false): fn += 1
    case (false, false): vn += 1
    }

    let marca = esperado == detectado ? "✓" : "✗ ERROU"
    print("\n[\(i+1)] \(gabarito[i][0])  detector disse: \(detectado ? "PERGUNTA" : "ruído")  \(marca)")
    print("    ouviu: \(texto)")

    if detectado && temAPI {
        let sem = consultar(fala: texto, comBriefing: false)
        let com = consultar(fala: texto, comBriefing: briefing != nil)
        if let sem, let com {
            tempos.append(esperaDoVAD + tTrans + com.1)
            print("    SEM briefing: \(sem.0)")
            print("    COM briefing: \(com.0)")
            print(String(format: "    tempos: transcrição %.0fms · LLM %.0fms · ATRASO TOTAL %.1fs",
                         tTrans * 1000, com.1 * 1000, esperaDoVAD + tTrans + com.1))
            comparacoes.append((texto, sem.0, com.0))
        }
    } else if detectado {
        print(String(format: "    (API desligada) transcrição %.0fms", tTrans * 1000))
    }
}

whisper_free(ctx)

print("\n" + String(repeating: "═", count: 78))
print("DETECTOR DE PERGUNTA")
let recall = vp + fn > 0 ? Double(vp) / Double(vp + fn) * 100 : 0
let precisao = vp + fp > 0 ? Double(vp) / Double(vp + fp) * 100 : 0
print(String(format: "  pegou %d de %d perguntas reais  → recall %.0f%%  (meta: ≥70%%)", vp, vp + fn, recall))
print(String(format: "  %d alarmes falsos em %d ruídos   → precisão %.0f%%", fp, fp + vn, precisao))
if !tempos.isEmpty {
    let m = tempos.reduce(0, +) / Double(tempos.count)
    print(String(format: "\nLATÊNCIA\n  atraso médio até a sugestão: %.1f s  (pior: %.1f s)", m, tempos.max()!))
}
if !comparacoes.isEmpty {
    print("\nUTILIDADE — leia as duas colunas e decida: a COM briefing te serviria?")
    print("  (critério de corte: menos de 30% de sugestões usáveis derruba a ideia)")
}
print(String(repeating: "═", count: 78))
