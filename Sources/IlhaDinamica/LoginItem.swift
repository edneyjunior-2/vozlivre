import ServiceManagement

/// Controla o "abrir junto com o Mac" via SMAppService (login item, macOS 13+).
enum LoginItem {

    enum LoginError: Error, CustomStringConvertible {
        case requerAprovacao
        var description: String {
            "Ative a Ilha Dinâmica em Ajustes do Sistema › Geral › Itens de Início."
        }
    }

    static var ativo: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func definir(_ ligar: Bool) throws -> Bool {
        if ligar {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
            if SMAppService.mainApp.status == .requiresApproval {
                throw LoginError.requerAprovacao
            }
        } else {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        }
        return ativo
    }
}
