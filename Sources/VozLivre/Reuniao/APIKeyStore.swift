import Foundation
import Security

/// Guarda a chave da API do Google (Gemini) no Keychain do Mac (nunca em texto puro em disco).
enum APIKeyStore {
    // Nome mantido de propósito após a fusão com o VozLivre: mudá-lo faria o app
    // perder a chave que o usuário já tinha guardado no Keychain.
    private static let service = "com.edneyjunior.resumoaula"
    private static let account = "gemini-api-key"

    static var chave: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var resultado: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &resultado)
        guard status == errSecSuccess, let data = resultado as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static var configurada: Bool {
        guard let c = chave else { return false }
        return !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    static func salvar(_ chave: String) -> Bool {
        let data = Data(chave.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var atributos = query
        atributos[kSecValueData as String] = data
        let status = SecItemAdd(atributos as CFDictionary, nil)
        return status == errSecSuccess
    }
}

// MARK: - Chave do classificador Jev (TypeSafe)

extension APIKeyStore {
    private static let contaJEV = "typesafe-api-key"

    /// Mesma conta do Chaveiro, outro "account" — assim as duas chaves convivem.
    private static func buscar(conta: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: conta,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var resultado: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &resultado) == errSecSuccess,
              let data = resultado as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func gravar(_ valor: String, conta: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: conta
        ]
        SecItemDelete(query as CFDictionary)
        guard !valor.isEmpty else { return true }
        var atributos = query
        atributos[kSecValueData as String] = Data(valor.utf8)
        return SecItemAdd(atributos as CFDictionary, nil) == errSecSuccess
    }

    private static let contaAnthropic = "anthropic-api-key"

    static var chaveJEV: String? { buscar(conta: contaJEV) }
    static var chaveAnthropic: String? { buscar(conta: contaAnthropic) }

    @discardableResult
    static func salvarAnthropic(_ valor: String) -> Bool { gravar(valor, conta: contaAnthropic) }

    @discardableResult
    static func salvarJEV(_ valor: String) -> Bool { gravar(valor, conta: contaJEV) }
}
