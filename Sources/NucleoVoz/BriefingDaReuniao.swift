import Foundation

/// O contexto que você escreve antes de começar a reunião.
///
/// Medido em 29/10/2026 com 6 perguntas reais: **sem este texto, nenhuma das
/// sugestões do assistente servia** — todas diziam alguma variação de "verifique com
/// a equipe". Com ele, as 6 viraram respostas que dava para falar na hora.
///
/// É a diferença entre o assistente existir ou não. Por isso ele aparece no topo da
/// aba Reunião, e não escondido nos ajustes.
public enum BriefingDaReuniao {

    private static let chaveTexto = "briefingDaReuniao"
    private static let chaveLembrar = "briefingLembrar"

    /// Limite prático. O contexto vai junto de cada consulta ao assistente, então
    /// texto gigante encarece e dilui — algumas linhas densas valem mais que páginas.
    public static let limiteDeCaracteres = 4000

    public static var texto: String {
        get { UserDefaults.standard.string(forKey: chaveTexto) ?? "" }
        set {
            UserDefaults.standard.set(String(newValue.prefix(limiteDeCaracteres)),
                                      forKey: chaveTexto)
        }
    }

    /// Reunião recorrente com o mesmo cliente reaproveita o texto; reunião avulsa
    /// começa limpa. Quem decide é o usuário.
    public static var lembrarEntreReunioes: Bool {
        get { UserDefaults.standard.object(forKey: chaveLembrar) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: chaveLembrar) }
    }

    public static var preenchido: Bool {
        !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Trecho pronto para entrar no prompt, ou vazio se não houver contexto.
    public static func paraPrompt() -> String {
        guard preenchido else { return "" }
        return """
        Contexto desta reunião, escrito por quem está participando:
        \(texto.trimmingCharacters(in: .whitespacesAndNewlines))
        """
    }

    /// Chamado quando uma reunião termina.
    public static func aoEncerrarReuniao() {
        if !lembrarEntreReunioes { texto = "" }
    }
}
