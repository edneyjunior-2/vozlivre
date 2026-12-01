import Foundation
import NucleoVoz

// Suíte rápida do Modo Reunião: só lógica pura, sem áudio, sem rede, sem janela.
// Roda no portão de qualidade antes de cada instalação.

var falhas = 0
@MainActor func conferir(_ titulo: String, _ condicao: Bool) {
    print(condicao ? "  ✓ \(titulo)" : "  ✗ \(titulo)")
    if !condicao { falhas += 1 }
}

print("RESPOSTAS DE CONTROLE — não podem vazar como texto na tela")
conferir("IGNORAR é recusa", RespostaDaIA.ehRecusa("IGNORAR"))
conferir("SEM_BASE é recusa", RespostaDaIA.ehRecusa("SEM_BASE"))
conferir("minúscula também", RespostaDaIA.ehRecusa("sem_base"))
conferir("com espaço em volta", RespostaDaIA.ehRecusa("  SEM_BASE\n"))
conferir("prefixo parcial no streaming (SEM_B)", RespostaDaIA.ehRecusa("SEM_B"))
conferir("prefixo parcial no streaming (IGN)", RespostaDaIA.ehRecusa("IGN"))
conferir("dica de verdade NÃO é recusa",
         !RespostaDaIA.ehRecusa("O prazo é contado em dias úteis, com recesso."))
conferir("dica que menciona a palavra no meio NÃO é recusa",
         !RespostaDaIA.ehRecusa("Pode ignorar o alerta anterior, já foi corrigido."))
conferir("texto vazio não é recusa", !RespostaDaIA.ehRecusa(""))

print("\nOS DOIS MOTIVOS SÃO DISTINTOS — é o que faz a janela avisar em vez de calar")
conferir("SEM_BASE é falta de material", RespostaDaIA.ehSemBase("SEM_BASE"))
conferir("IGNORAR NÃO é falta de material", !RespostaDaIA.ehSemBase("IGNORAR"))
conferir("dica normal NÃO é falta de material",
         !RespostaDaIA.ehSemBase("Rodou em produção desde 15/09."))

print("\nMOTIVO DA FALHA DO GEMINI — ⚠ sem isso a próxima falha vira adivinhação")
@MainActor func motivo(_ texto: String) -> String {
    RespostaDaIA.motivoDaFalhaDoGemini(Data(texto.utf8))
}
conferir("bloqueio de segurança aparece",
         motivo(#"{"candidates":[{"finishReason":"SAFETY"}]}"#).contains("finishReason=SAFETY"))
conferir("corte por tokens aparece e é explicado",
         motivo(#"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#).contains("MAX_TOKENS")
         && motivo(#"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#).contains("cota"))
conferir("recitação aparece",
         motivo(#"{"candidates":[{"finishReason":"RECITATION"}]}"#).contains("RECITATION"))
conferir("erro da API aparece com a mensagem",
         motivo(#"{"error":{"message":"API key not valid"}}"#).contains("API key not valid"))
conferir("bloqueio do prompt aparece",
         motivo(#"{"promptFeedback":{"blockReason":"OTHER"}}"#).contains("blockReason=OTHER"))
conferir("resposta sem nada reconhecível mostra o corpo",
         motivo(#"{"surpresa":1}"#).contains("corpo:"))
conferir("nunca devolve vazio", !motivo("").isEmpty)

print("\n" + String(repeating: "─", count: 60))
if falhas == 0 {
    print("✓ Modo Reunião: todas as regras passaram")
} else {
    print("✗ Modo Reunião: \(falhas) regra(s) quebrada(s)")
    exit(1)
}
