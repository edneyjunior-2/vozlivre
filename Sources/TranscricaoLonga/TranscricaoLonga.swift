import Foundation
import CWhisper

/// Uma fala transcrita, com o horário real dentro da gravação.
public struct TrechoTranscrito: Sendable, Equatable {
    public let inicio: Double   // segundos desde o começo do áudio
    public let fim: Double
    public let texto: String

    public init(inicio: Double, fim: Double, texto: String) {
        self.inicio = inicio
        self.fim = fim
        self.texto = texto
    }
}

/// O que aconteceu na transcrição, para o diagnóstico e para os testes.
public struct ResumoDaTranscricao: Sendable {
    public var trechosDeFala = 0
    public var blocos = 0
    public var segmentos = 0
    public var descartadosPorSilencio = 0
    public var descartadosPorFantasma = 0
    public var repeticoesRemovidas = 0
}

/// Transcrição de gravações longas (Modo Reunião).
///
/// Antes a reunião inteira ia numa chamada só de `whisper_full` com o VAD embutido
/// ligado. O VAD do whisper.cpp concatena toda a fala num buffer único e transcreve
/// esse buffer: os horários se perdem e, em áudio com ruído, a reunião de 01/12/2026
/// saiu como UM trecho de 00:29 a 19:52 com uma frase — ou, sem VAD, como
/// "Vamos lá" repetido 24 vezes.
///
/// Aqui o VAD só ACHA a fala; cada bloco de até ~28 s é transcrito sozinho, com
/// horário, e o que sai passa por um filtro de frases-fantasma.
public enum TranscricaoLonga {
    public static let taxa = 16_000

    // MARK: 1. Onde há fala

    /// Trechos com fala, em segundos.
    public static func trechosDeFala(amostras: [Float], caminhoVAD: String) -> [(inicio: Double, fim: Double)] {
        var cp = whisper_vad_default_context_params()
        cp.n_threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
        cp.use_gpu = false   // o Silero é pequeno; na CPU não disputa a GPU com o Whisper
        guard let vctx = whisper_vad_init_from_file_with_params(caminhoVAD, cp) else { return [] }
        defer { whisper_vad_free(vctx) }

        var vp = whisper_vad_default_params()
        vp.threshold = 0.5
        vp.min_speech_duration_ms = 250
        // 100 ms (padrão) quebra a fala em cada respiração; 500 ms junta a frase.
        vp.min_silence_duration_ms = 500
        vp.speech_pad_ms = 200          // 30 ms corta consoante nas bordas
        vp.max_speech_duration_s = 25   // fala contínua longa vira vários trechos

        guard let segs = amostras.withUnsafeBufferPointer({
            whisper_vad_segments_from_samples(vctx, vp, $0.baseAddress, Int32($0.count))
        }) else { return [] }
        defer { whisper_vad_free_segments(segs) }

        let duracao = Double(amostras.count) / Double(taxa)
        var saida: [(Double, Double)] = []
        for i in 0..<whisper_vad_segments_n_segments(segs) {
            // O whisper.cpp devolve centésimos de segundo.
            let t0 = max(0, Double(whisper_vad_segments_get_segment_t0(segs, i)) / 100)
            let t1 = min(duracao, Double(whisper_vad_segments_get_segment_t1(segs, i)) / 100)
            if t1 > t0 { saida.append((t0, t1)) }
        }
        return saida
    }

    // MARK: 2. Blocos para o modelo

    /// Junta trechos vizinhos em blocos de até `duracaoMaxima` segundos.
    ///
    /// Bloco curto demais perde contexto (o modelo erra mais em meia frase); longo
    /// demais passa da janela de 30 s do Whisper e volta o problema do buffer único.
    public static func agrupar(_ falas: [(inicio: Double, fim: Double)],
                               duracaoMaxima: Double = 28,
                               pausaMaxima: Double = 2.0) -> [(inicio: Double, fim: Double)] {
        var blocos: [(inicio: Double, fim: Double)] = []
        for f in falas {
            if var ultimo = blocos.last,
               f.inicio - ultimo.fim <= pausaMaxima,
               f.fim - ultimo.inicio <= duracaoMaxima {
                ultimo.fim = max(ultimo.fim, f.fim)
                blocos[blocos.count - 1] = ultimo
            } else {
                blocos.append(f)
            }
        }
        return blocos
    }

    // MARK: 3. Transcrição

    /// Transcreve uma gravação longa. Bloqueia até terminar; chame fora da main thread.
    ///
    /// - Parameter progresso: fração concluída (0…1), chamada a cada bloco.
    public static func transcrever(contexto ctx: OpaquePointer,
                                   amostras: [Float],
                                   caminhoVAD: String,
                                   prompt: String,
                                   idioma: String = "pt",
                                   progresso: ((Double) -> Void)? = nil,
                                   depurar: ((_ inicio: Double, _ texto: String, _ confianca: Float, _ semFala: Float, _ veredito: FiltroDeFantasma.Veredito) -> Void)? = nil) -> (trechos: [TrechoTranscrito], resumo: ResumoDaTranscricao) {
        var resumo = ResumoDaTranscricao()
        let falas = trechosDeFala(amostras: amostras, caminhoVAD: caminhoVAD)
        resumo.trechosDeFala = falas.count
        let blocos = agrupar(falas)
        resumo.blocos = blocos.count

        let cIdioma = strdup(idioma)
        let cPrompt = strdup(prompt)
        defer { free(cIdioma); free(cPrompt) }

        var trechos: [TrechoTranscrito] = []
        for (n, bloco) in blocos.enumerated() {
            let a = max(0, Int(bloco.inicio * Double(taxa)))
            let b = min(amostras.count, Int(bloco.fim * Double(taxa)))
            guard b - a >= taxa / 4 else { continue }   // < 0,25 s não é fala útil

            var p = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH)
            p.print_realtime = false
            p.print_progress = false
            p.print_timestamps = false
            p.print_special = false
            p.translate = false
            p.no_timestamps = false
            p.no_context = true          // um bloco ruim não contamina o seguinte
            p.single_segment = false
            p.suppress_nst = true        // sem "(música)", "[aplausos]" etc.
            p.vad = false                // a fala já foi achada acima
            p.n_threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
            p.language = UnsafePointer(cIdioma)
            p.initial_prompt = UnsafePointer(cPrompt)

            let status = amostras.withUnsafeBufferPointer { buf in
                whisper_full(ctx, p, buf.baseAddress! + a, Int32(b - a))
            }
            if status == 0 {
                let eot = whisper_token_eot(ctx)
                for i in 0..<whisper_full_n_segments(ctx) {
                    resumo.segmentos += 1
                    guard let c = whisper_full_get_segment_text(ctx, i) else { continue }
                    let texto = String(cString: c).trimmingCharacters(in: .whitespacesAndNewlines)

                    var soma: Float = 0, qtd: Float = 0
                    for t in 0..<whisper_full_n_tokens(ctx, i) {
                        let d = whisper_full_get_token_data(ctx, i, t)
                        if d.id >= eot { continue }   // tokens especiais
                        soma += d.p; qtd += 1
                    }
                    let confianca = qtd > 0 ? soma / qtd : 0
                    let semFala = whisper_full_get_segment_no_speech_prob(ctx, i)

                    let veredito = FiltroDeFantasma.avaliar(texto: texto, confianca: confianca, semFala: semFala)
                    depurar?(bloco.inicio + Double(whisper_full_get_segment_t0(ctx, i)) / 100, texto, confianca, semFala, veredito)
                    switch veredito {
                    case .vazio, .silencio:
                        resumo.descartadosPorSilencio += 1
                        continue
                    case .fantasma:
                        resumo.descartadosPorFantasma += 1
                        continue
                    case .valido:
                        break
                    }

                    // Horários do segmento vêm em centésimos, relativos ao bloco.
                    let t0 = bloco.inicio + Double(whisper_full_get_segment_t0(ctx, i)) / 100
                    let t1 = bloco.inicio + Double(whisper_full_get_segment_t1(ctx, i)) / 100
                    trechos.append(TrechoTranscrito(inicio: t0, fim: max(t0, min(t1, bloco.fim)), texto: texto))
                }
            }
            progresso?(Double(n + 1) / Double(blocos.count))
        }

        let semRepeticao = FiltroDeFantasma.removerRepeticoes(trechos)
        resumo.repeticoesRemovidas = trechos.count - semRepeticao.count
        return (semRepeticao, resumo)
    }

    // MARK: 4. Texto final

    /// "[mm:ss] fala", uma por linha. Acima de uma hora, "[h:mm:ss]".
    public static func textoComHorarios(_ trechos: [TrechoTranscrito]) -> String {
        trechos.map { "[\(horario($0.inicio))] \($0.texto)" }.joined(separator: "\n")
    }

    public static func horario(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        let h = t / 3600, m = (t % 3600) / 60, seg = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, seg) : String(format: "%02d:%02d", m, seg)
    }
}

// MARK: - Filtro de frases-fantasma

/// Decide se um segmento é fala de verdade ou invenção do modelo.
///
/// O Whisper foi treinado com vídeos legendados; diante de ruído ou silêncio ele
/// "completa" com o que costumava aparecer no fim desses vídeos. As frases abaixo
/// saíram da reunião de 01/12/2026 e da literatura do modelo.
public enum FiltroDeFantasma {
    public enum Veredito: Equatable { case valido, vazio, silencio, fantasma }

    /// Frases que o modelo inventa em ruído, já normalizadas (sem acento, minúsculas,
    /// só letras, números e espaço).
    public static let frasesFantasma: Set<String> = [
        "obrigado", "obrigada", "obrigado a todos", "obrigada a todos",
        "obrigado por assistir", "obrigada por assistir", "obrigado pela atencao",
        "vamos la", "e ai", "e ai pessoal", "tchau", "tchau tchau", "ate mais",
        "ate a proxima", "ate logo", "inscreva se no canal", "se inscreva no canal",
        "deixe seu like", "legendas pela comunidade amara org",
        "legenda por", "legendado por", "a cidade no brasil", "um dois tres quatro",
        "o que e isso", "olha o que eu acho", "musica", "aplausos", "risos",
        "sous titrage", "thank you", "thanks for watching", "you",
    ]

    /// Limites calibrados com a reunião de 01/12/2026 e a suíte `Testes/casos`.
    /// Frase-fantasma conhecida só passa se o modelo estiver MUITO seguro.
    public static let confiancaMinimaParaFraseConhecida: Float = 0.85
    /// Regra do próprio Whisper (no_speech > 0,6 com confiança baixa = silêncio).
    public static let semFalaMaximo: Float = 0.6
    public static let confiancaMinimaComSemFalaAlto: Float = 0.5

    public static func avaliar(texto: String, confianca: Float, semFala: Float) -> Veredito {
        let n = normalizar(texto)
        if n.isEmpty { return .vazio }
        if semFala > semFalaMaximo && confianca < confiancaMinimaComSemFalaAlto { return .silencio }
        if frasesFantasma.contains(n) && confianca < confiancaMinimaParaFraseConhecida { return .fantasma }
        if temLaco(n) { return .fantasma }
        return .valido
    }

    /// Tira repetição seguida do mesmo texto, mesmo vinda de blocos diferentes.
    public static func removerRepeticoes(_ trechos: [TrechoTranscrito]) -> [TrechoTranscrito] {
        var saida: [TrechoTranscrito] = []
        for t in trechos {
            if let ultimo = saida.last, normalizar(ultimo.texto) == normalizar(t.texto) { continue }
            saida.append(t)
        }
        return saida
    }

    /// O mesmo pedaço de 1 a 4 palavras repetido 4 vezes ou mais em sequência:
    /// o laço clássico do decodificador ("sim sim sim sim sim…").
    static func temLaco(_ normalizado: String) -> Bool {
        let p = normalizado.split(separator: " ")
        guard p.count >= 8 else { return false }
        for tam in 1...4 {
            var i = 0
            while i + tam * 4 <= p.count {
                let bloco = p[i..<i + tam]
                var reps = 1
                var j = i + tam
                while j + tam <= p.count, p[j..<j + tam] == bloco { reps += 1; j += tam }
                if reps >= 4 { return true }
                i += 1
            }
        }
        return false
    }

    public static func normalizar(_ s: String) -> String {
        let semAcento = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            .lowercased()
        return semAcento.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
