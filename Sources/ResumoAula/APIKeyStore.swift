import Foundation
import Security

/// Guarda a chave da API do Google (Gemini) no Keychain do Mac (nunca em texto puro em disco).
enum APIKeyStore {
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
