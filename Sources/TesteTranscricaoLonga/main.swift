// Teste da transcrição longa (Modo Reunião).
//
// Monta uma "reunião" artificial: as frases de Testes/casos separadas por silêncio
// e por ruído, em posições conhecidas. Transcreve com o mesmo código do app e
// confere: todas as frases saem, em ordem, no horário certo, e o ruído não vira
// texto. Spec: .claude/specs/reuniao-transcricao-confiavel.md
//
// uso:
//   TesteTranscricaoLonga <modelo.bin> <vad.bin> <pasta-dos-casos>
//   TesteTranscricaoLonga <modelo.bin> <vad.bin> --arquivo <audio>   (transcreve e mostra cada segmento)

import Foundation
import AVFoundation
import CWhisper
import NucleoVoz
import TranscricaoLonga

let args = CommandLine.arguments
guard args.count >= 4 else {
    print("uso: TesteTranscricaoLonga <modelo> <vad> <pasta> | --arquivo <audio>"); exit(2)
}
let (modeloPath, vadPath) = (args[1], args[2])

// MARK: Áudio

func amostras16k(_ url: URL) throws -> [Float] {
    let arq = try AVAudioFile(forReading: url)
    let fmt = arq.processingFormat
    guard let entrada = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(arq.length))
    else { throw NSError(domain: "buffer", code: 1) }
    try arq.read(into: entrada)
    guard let destino = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
          let conv = AVAudioConverter(from: fmt, to: destino),
          let saida = AVAudioPCMBuffer(pcmFormat: destino,
                                       frameCapacity: AVAudioFrameCount(Double(entrada.frameLength) * 16000 / fmt.sampleRate) + 1024)
    else { throw NSError(domain: "conv", code: 1) }
    var entregue = false
    var erro: NSError?
    _ = conv.convert(to: saida, error: &erro) { _, st in
        if entregue { st.pointee = .endOfStream; return nil }
        entregue = true; st.pointee = .haveData; return entrada
    }
    guard let d = saida.floatChannelData else { throw NSError(domain: "saida", code: 1) }
    return Array(UnsafeBufferPointer(start: d[0], count: Int(saida.frameLength)))
}

/// Ruído de fundo de sala (rosa aproximado), em nível baixo e determinístico.
func ruido(segundos: Double, amplitude: Float, semente: UInt64) -> [Float] {
    var x = semente
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    return (0..<Int(segundos * 16000)).map { _ in
        x = x &* 6364136223846793005 &+ 1442695040888963407
        let branco = Float(Int64(bitPattern: x >> 1) % 20000) / 10000 - 1
        b0 = 0.99765 * b0 + branco * 0.0990460
        b1 = 0.96300 * b1 + branco * 0.2965164
        b2 = 0.57000 * b2 + branco * 1.0526913
        return (b0 + b1 + b2 + branco * 0.1848) * amplitude * 0.2
    }
}

// MARK: Motor

var cp = whisper_context_default_params()
cp.use_gpu = true
cp.flash_attn = true
guard let ctx = whisper_init_from_file_with_params(modeloPath, cp) else {
    print("✗ modelo não carregou: \(modeloPath)"); exit(1)
}
/// `exit` não roda `defer` de topo: sem soltar o modelo antes, o Metal aborta na
/// saída e o teste devolveria código de erro mesmo passando.
func sair(_ codigo: Int32) -> Never { whisper_free(ctx); exit(codigo) }
let prompt = Vocabulario.prompt()

func mostrar(_ inicio: Double, _ texto: String, _ conf: Float, _ semFala: Float, _ v: FiltroDeFantasma.Veredito) {
    let marca = v == .valido ? "  " : "✗ "
    print(String(format: "  %@[%@] conf=%.2f semFala=%.2f %@  %@", marca, TranscricaoLonga.horario(inicio), conf, semFala,
                 "\(v)".padding(toLength: 8, withPad: " ", startingAt: 0), texto))
}

// MARK: Modo arquivo (manual)

if args[3] == "--arquivo", args.count >= 5 {
    let pcm = try amostras16k(URL(fileURLWithPath: args[4]))
    let t0 = Date()
    let (trechos, r) = TranscricaoLonga.transcrever(contexto: ctx, amostras: pcm, caminhoVAD: vadPath,
                                                    prompt: prompt, depurar: mostrar)
    print("\n── Resultado (\(String(format: "%.0f", Date().timeIntervalSince(t0))) s) ──")
    print(TranscricaoLonga.textoComHorarios(trechos))
    print("\nfala: \(r.trechosDeFala) trechos, \(r.blocos) blocos, \(r.segmentos) segmentos; " +
          "descartados: \(r.descartadosPorSilencio) silêncio, \(r.descartadosPorFantasma) fantasma, " +
          "\(r.repeticoesRemovidas) repetição")
    sair(0)
}

// MARK: Reunião artificial

let pasta = args[3]
struct Frase { let arquivo: String; let esperado: String; var inicio = 0.0; var fim = 0.0 }

var frases: [Frase] = []
if let tsv = try? String(contentsOfFile: "\(pasta)/casos.tsv", encoding: .utf8) {
    for linha in tsv.split(separator: "\n").dropFirst() {
        let c = linha.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard c.count >= 2, !c[1].hasPrefix("(") else { continue }   // "(vazio)" fica de fora
        frases.append(Frase(arquivo: c[0], esperado: c[1]))
    }
}
guard !frases.isEmpty else { print("✗ sem casos em \(pasta)"); sair(1) }

var audio: [Float] = []
var zonasDeRuido: [(Double, Double)] = []
@MainActor func agora() -> Double { Double(audio.count) / 16000 }

for (i, _) in frases.enumerated() {
    if i % 3 == 2 {
        // A cada três, a frase vem colada na anterior (pausa de 0,8 s): as duas caem
        // no MESMO bloco, e o horário da segunda depende do mapeamento de tempo
        // dentro do bloco — é onde o resto do VAD do ditado errava.
        audio += ruido(segundos: 0.8, amplitude: 0.001, semente: UInt64(200 + i))
    } else {
        // Antes da frase: silêncio quase total e ruído de sala, alternando a ordem.
        let r = ruido(segundos: 6, amplitude: 0.02, semente: UInt64(i + 1))
        let s = ruido(segundos: 3, amplitude: 0.001, semente: UInt64(100 + i))
        let z0 = agora()
        audio += i % 2 == 0 ? r + s : s + r
        zonasDeRuido.append((z0 + 0.5, agora() - 0.5))
    }
    frases[i].inicio = agora()
    audio += try amostras16k(URL(fileURLWithPath: "\(pasta)/\(frases[i].arquivo)"))
    frases[i].fim = agora()
}
let z0 = agora()
audio += ruido(segundos: 20, amplitude: 0.02, semente: 999)   // 20 s finais só de ruído
zonasDeRuido.append((z0 + 0.5, agora()))

// O app transcreve a reunião no MESMO contexto que o ditado e o ao vivo usam,
// com VAD ligado. Essas chamadas deixam no contexto uma tabela que remapeia os
// horários (revisão de 01/12/2026). Simula um ditado antes, para o teste pegar isso.
do {
    var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
    p.print_realtime = false; p.print_progress = false
    p.vad = true
    let lang = strdup("pt"), vad = strdup(vadPath)
    p.language = UnsafePointer(lang); p.vad_model_path = UnsafePointer(vad)
    let ditado = try amostras16k(URL(fileURLWithPath: "\(pasta)/curta.wav"))
    _ = ditado.withUnsafeBufferPointer { whisper_full(ctx, p, $0.baseAddress, Int32($0.count)) }
    free(lang); free(vad)
}

print("REUNIÃO ARTIFICIAL — \(frases.count) frases, \(String(format: "%.0f", agora())) s de áudio\n")
let t0 = Date()
let (trechos, resumo) = TranscricaoLonga.transcrever(contexto: ctx, amostras: audio, caminhoVAD: vadPath,
                                                     prompt: prompt, depurar: mostrar)
print("\n(\(String(format: "%.1f", Date().timeIntervalSince(t0))) s)  \(resumo)\n")

// MARK: Verificação

func palavras(_ s: String) -> [String] { FiltroDeFantasma.normalizar(s).split(separator: " ").map(String.init) }
func distancia(_ a: [String], _ b: [String]) -> Int {
    var ant = Array(0...b.count)
    for (i, x) in a.enumerated() {
        var at = [i + 1]
        for (j, y) in b.enumerated() { at.append(min(ant[j + 1] + 1, at[j] + 1, ant[j] + (x == y ? 0 : 1))) }
        ant = at
    }
    return ant[b.count]
}

var falhas: [String] = []
var somaErros = 0, somaPalavras = 0

for f in frases {
    // Tudo que começou dentro (ou perto) da frase pertence a ela.
    // (limite inferior: o fim da frase anterior, para frases coladas não se misturarem)
    let anteriorFim = frases.last(where: { $0.fim <= f.inicio })?.fim ?? 0
    let meus = trechos.filter { $0.inicio >= max(f.inicio - 2, anteriorFim - 0.3) && $0.inicio <= f.fim + 0.5 }
    let obtido = meus.map(\.texto).joined(separator: " ")
    let e = distancia(palavras(f.esperado), palavras(obtido))
    somaErros += e; somaPalavras += palavras(f.esperado).count
    let wer = 100 * Double(e) / Double(max(1, palavras(f.esperado).count))
    let horaOk = meus.first.map { abs($0.inicio - f.inicio) <= 2 } ?? false
    print(String(format: "%@ %@ WER %4.1f%%  [%@]  %@", horaOk && !obtido.isEmpty ? "✓" : "✗",
                 f.arquivo.padding(toLength: 14, withPad: " ", startingAt: 0), wer,
                 TranscricaoLonga.horario(f.inicio), obtido.isEmpty ? "(nada)" : obtido))
    if obtido.isEmpty { falhas.append("frase sumiu: \(f.arquivo)") }
    else if !horaOk { falhas.append("horário fora de 2 s: \(f.arquivo)") }
}

let werMedio = 100 * Double(somaErros) / Double(max(1, somaPalavras))
print(String(format: "\nWER médio: %.1f%% (limite 8%%)", werMedio))
if werMedio > 8 { falhas.append(String(format: "WER médio %.1f%% acima de 8%%", werMedio)) }

for t in trechos {
    if zonasDeRuido.contains(where: { t.inicio >= $0.0 && t.fim <= $0.1 }) {
        falhas.append("ruído virou texto em [\(TranscricaoLonga.horario(t.inicio))]: \(t.texto)")
    }
}
for (a, b) in zip(trechos, trechos.dropFirst())
where FiltroDeFantasma.normalizar(a.texto) == FiltroDeFantasma.normalizar(b.texto) {
    falhas.append("linha repetida em sequência: \(b.texto)")
}

// Regras do filtro, sem modelo.
let regras: [(String, Bool)] = [
    ("'Vamos lá.' com confiança baixa é fantasma",
     FiltroDeFantasma.avaliar(texto: "Vamos lá.", confianca: 0.4, semFala: 0.1) == .fantasma),
    ("'Obrigado.' com confiança muito alta passa",
     FiltroDeFantasma.avaliar(texto: "Obrigado.", confianca: 0.95, semFala: 0.0) == .valido),
    ("laço 'sim sim sim…' é fantasma",
     FiltroDeFantasma.avaliar(texto: "Sim, sim, sim, sim, sim, sim, sim, sim.", confianca: 0.9, semFala: 0) == .fantasma),
    ("frase normal passa",
     FiltroDeFantasma.avaliar(texto: "Confirma o prazo pra mim.", confianca: 0.7, semFala: 0.1) == .valido),
    ("só pontuação é vazio",
     FiltroDeFantasma.avaliar(texto: " ... ", confianca: 0.9, semFala: 0) == .vazio),
    ("horário acima de 1 h", TranscricaoLonga.horario(3725) == "1:02:05"),
    ("'Obrigado.' real (confiança 0,7) passa",
     FiltroDeFantasma.avaliar(texto: "Obrigado.", confianca: 0.7, semFala: 0.0) == .valido),
    ("frase de legenda com 0,8 é fantasma",
     FiltroDeFantasma.avaliar(texto: "Obrigado por assistir!", confianca: 0.8, semFala: 0.0) == .fantasma),
    ("'Sim.' repetido 4 min depois fica",
     FiltroDeFantasma.removerRepeticoes([TrechoTranscrito(inicio: 190, fim: 191, texto: "Sim."),
                                         TrechoTranscrito(inicio: 465, fim: 466, texto: "Sim.")]).count == 2),
    ("'Sim.' repetido 1 s depois sai",
     FiltroDeFantasma.removerRepeticoes([TrechoTranscrito(inicio: 190, fim: 191, texto: "Sim."),
                                         TrechoTranscrito(inicio: 192, fim: 193, texto: "Sim.")]).count == 1),
    ("monólogo de 50 s fica num bloco só (sem cortar palavra)",
     TranscricaoLonga.agrupar([(inicio: 10, fim: 60.8)]).count == 1),
    ("trechos vizinhos não passam de 28 s juntos",
     TranscricaoLonga.agrupar([(inicio: 0, fim: 20), (inicio: 21, fim: 35)]).count == 2),
]
for (nome, ok) in regras where !ok { falhas.append("regra: \(nome)") }

print(String(repeating: "─", count: 60))
if falhas.isEmpty {
    print("✓ Transcrição longa: todos os critérios passaram")
    sair(0)
}
for f in falhas { print("✗ \(f)") }
sair(1)
