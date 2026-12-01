import NucleoVoz
import AppKit
import Foundation

/// Peneira do meio do funil: decide se a fala é mesmo uma pergunta dirigida a você,
/// usando o classificador Jev (TypeSafe).
///
/// Medido em 29/10/2026 com 14 falas rotuladas, em português:
/// acerto bruto de 86% e latência média de 380 ms. O número bruto esconde o que
/// importa: **os dois erros vieram com confiança 0,46 e 0,34 — ele sabe quando está
/// em dúvida** — enquanto todos os ruídos corretamente identificados vieram com
/// confiança ≥ 0,82.
///
/// Por isso a regra aqui não é "obedecer ao classificador", é **só descartar quando
/// ele estiver confiante**. Com limiar 0,80, nos casos medidos ele cortou 8 de 8
/// ruídos sem descartar nenhuma pergunta real.
///
/// A assimetria é proposital: deixar passar uma fala à toa custa frações de centavo;
/// descartar uma pergunta de verdade custa a sugestão que você precisava.
enum ClassificadorJEV {

    /// Abaixo disto, a resposta é tratada como "não sei" e a fala segue adiante.
    ///
    /// Calibrado em 21/10/2026 com 11 falas rotuladas, incluindo perguntas SEM o nome
    /// do usuário. Em 0,80, "Me explica melhor essa parte dos testes" — pedido
    /// legítimo — caía exatamente no limiar e era descartado. Em 0,88, nenhuma
    /// pergunta real se perde e só um ruído passa.
    ///
    /// Acima de 0,95 o classificador vira enfeite: quase nada é descartado.
    private static let confiancaParaDescartar = 0.88
    /// Numa reunião, classificação atrasada não serve para nada.
    private static let tempoLimite: TimeInterval = 3

    static var configurado: Bool { APIKeyStore.chaveJEV?.isEmpty == false }

    /// Devolve `true` quando vale consultar a IA de verdade.
    ///
    /// Qualquer imprevisto — sem chave, sem rede, resposta estranha — resulta em
    /// `true`. O assistente nunca emudece por causa desta peneira.
    static func valeConsultar(_ fala: String, contexto: [String]) async -> Bool {
        guard let chave = APIKeyStore.chaveJEV, !chave.isEmpty else { return true }

        // QUEM é a pessoa importa mais que qualquer outra coisa aqui.
        //
        // Medido em 21/10/2026 com a mesma fala ("Ednei, como vocês garantem…"):
        // dizendo apenas "a pessoa dona deste computador", o classificador DESCARTOU
        // a pergunta com 0,88 de confiança; dizendo "Edney, dono do CRM Studio", ele
        // APROVOU com a mesma confiança. Sem o nome, não há como ligar o vocativo da
        // frase a quem está usando o app — e ele acaba descartando tudo.
        var quemSou = NSFullUserName()
        if BriefingDaReuniao.preenchido {
            quemSou += " — " + BriefingDaReuniao.texto.prefix(400)
        }

        var estado: [String: Any] = [
            "fala_capturada_na_reuniao": fala,
            "quem_usa_o_app": quemSou
        ]
        // Campo vazio só adiciona ruído ao classificador.
        let anteriores = contexto.suffix(3).joined(separator: " | ")
        if !anteriores.isEmpty { estado["ditas_antes"] = anteriores }

        let corpo: [String: Any] = [
            "state": estado,
            "model": "jev-latest",
            "questions": [
                "dirigida": [
                    "type": "choice",
                    "instructions": "Esta fala é uma pergunta dirigida a quem usa o app, esperando que ELE responda agora?",
                    "criteria": [
                        "sim": "Alguém pergunta algo a ele e espera resposta",
                        "nao": "Afirmação, saudação, conversa entre outras pessoas, ou pergunta dirigida a outra pessoa pelo nome"
                    ]
                ]
            ]
        ]
        guard let dados = try? JSONSerialization.data(withJSONObject: corpo),
              let url = URL(string: "https://api.typesafe.ai/v1/systemone") else { return true }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(chave)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = tempoLimite
        req.httpBody = dados

        do {
            let (resposta, http) = try await URLSession.shared.data(for: req)
            guard let status = http as? HTTPURLResponse, (200..<300).contains(status.statusCode) else {
                await registrar("JEV: resposta \((http as? HTTPURLResponse)?.statusCode ?? 0) — deixando passar")
                return true
            }
            // A resposta vem sob "answers"; ler da raiz devolve sempre vazio.
            guard let json = try? JSONSerialization.jsonObject(with: resposta) as? [String: Any],
                  let respostas = json["answers"] as? [String: Any],
                  let item = respostas["dirigida"] as? [String: Any],
                  let escolha = item["choice"] as? String else {
                await registrar("JEV: formato inesperado — deixando passar")
                return true
            }
            let confianca = (item["confidence"] as? Double) ?? 0

            if escolha == "nao" && confianca >= confiancaParaDescartar {
                await registrar(String(format: "JEV: descartou (confiança %.2f) — %@", confianca, String(fala.prefix(40))))
                return false
            }
            await registrar(String(format: "JEV: passou (%@, confiança %.2f)", escolha, confianca))
            return true
        } catch {
            await registrar("JEV: falhou (\(error.localizedDescription.prefix(40))) — deixando passar")
            return true
        }
    }

    private static func registrar(_ texto: String) async {
        await MainActor.run { Diagnostico.registrar(texto) }
    }
}
