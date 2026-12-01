import AppKit
import Carbon.HIToolbox

/// Modos de ativação (AC6 da v1), persistidos em UserDefaults.
enum ModoAtivacao: String {
    case pushToTalk   // segura pra falar, solta pra transcrever
    case toggle       // aperta liga, aperta desliga

    var descricao: String {
        switch self {
        case .pushToTalk: return "Segurar pra falar (push-to-talk)"
        case .toggle:     return "Apertar liga/desliga (toggle)"
        }
    }
}

/// Tipo de atalho: tecla normal/função (com modificadores opcionais) ou modificador isolado segurado.
enum TipoAtalho: Equatable {
    case tecla(keyCode: UInt32, modifiers: UInt32)
    case modificador(keyCode: UInt32)   // ex.: ⌥ direito segurado
}

/// Definição de um atalho persistível.
struct Atalho: Equatable {
    var tipo: TipoAtalho
    var nome: String
}

/// Registra o atalho global e dispara callbacks de pressionar/soltar (AC5).
/// - Tecla/função: Carbon RegisterEventHotKey (entrega pressed E released → push-to-talk).
/// - Modificador isolado: monitor de flagsChanged (NSEvent global + local).
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onPressed: (() -> Void)?
    var onReleased: (() -> Void)?
    /// Diagnóstico: dispara pra QUALQUER modificador reconhecido, mesmo que não seja
    /// o atalho configurado — usado pra descobrir o que um teclado (ex.: Bluetooth)
    /// está realmente mandando.
    var onEventoQualquerModificador: ((UInt32, Bool) -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var monitorGlobal: Any?
    private var monitorLocal: Any?
    private let signature: OSType = 0x565A4C56 // 'VZLV'

    // Debounce do modificador isolado: alguns teclados Bluetooth mandam um solavanco
    // (solta-e-aperta em milissegundos) em vez de uma pressão contínua estável. Sem
    // isso, cada solavanco vira um toque completo (ativa e desativa sozinho).
    private var tarefaSoltarPendente: DispatchWorkItem?
    private let janelaDebounce: TimeInterval = 0.15

    private init() {}

    /// (Re)registra o atalho. Devolve false só no caso Carbon falhar (ex.: já usado pelo sistema).
    @discardableResult
    func registrar(_ atalho: Atalho) -> Bool {
        desregistrar()
        switch atalho.tipo {
        case .tecla(let keyCode, let modifiers):
            return registrarTecla(keyCode: keyCode, modifiers: modifiers)
        case .modificador(let keyCode):
            registrarModificador(keyCode: keyCode)
            return true
        }
    }

    func desregistrar() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef); self.hotKeyRef = nil }
        if let handlerRef { RemoveEventHandler(handlerRef); self.handlerRef = nil }
        if let m = monitorGlobal { NSEvent.removeMonitor(m); monitorGlobal = nil }
        if let m = monitorLocal { NSEvent.removeMonitor(m); monitorLocal = nil }
    }

    // MARK: Tecla / função (Carbon)

    private func registrarTecla(keyCode: UInt32, modifiers: UInt32) -> Bool {
        var eventSpecs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]

        let callback: EventHandlerUPP = { _, eventRef, _ in
            guard let eventRef else { return noErr }
            let kind = GetEventKind(eventRef)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if kind == UInt32(kEventHotKeyPressed) {
                        HotkeyManager.shared.onPressed?()
                    } else if kind == UInt32(kEventHotKeyReleased) {
                        HotkeyManager.shared.onReleased?()
                    }
                }
            }
            return noErr
        }

        InstallEventHandler(GetApplicationEventTarget(), callback, 2, &eventSpecs, nil, &handlerRef)

        let hotKeyID = EventHotKeyID(signature: signature, id: 1)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        return status == noErr
    }

    // MARK: Modificador isolado (flagsChanged)

    private func registrarModificador(keyCode alvo: UInt32) {
        guard let flag = KeyInfo.flag(deModificador: alvo) else { return }

        let handler: (NSEvent) -> Void = { event in
            let kc = UInt32(event.keyCode)
            if let flagQualquer = KeyInfo.flag(deModificador: kc) {
                HotkeyManager.shared.onEventoQualquerModificador?(kc, event.modifierFlags.contains(flagQualquer))
            }
            guard kc == alvo else { return }

            // Sem trava de estado aqui de propósito — onPressed/onReleased já são
            // idempotentes do lado do DictationController (guard !gravando / guard
            // gravando), então é seguro disparar de novo sem risco de ficar "preso".
            let manager = HotkeyManager.shared
            if event.modifierFlags.contains(flag) {
                // Pressionou — cancela qualquer "soltar" pendente (era só solavanco).
                manager.tarefaSoltarPendente?.cancel()
                manager.tarefaSoltarPendente = nil
                manager.onPressed?()
            } else {
                // Soltou — não confirma na hora; espera a janela de debounce pra ver
                // se não é um solavanco (solta-e-aperta rápido demais pra ser real).
                let tarefa = DispatchWorkItem { manager.onReleased?() }
                manager.tarefaSoltarPendente = tarefa
                DispatchQueue.main.asyncAfter(deadline: .now() + manager.janelaDebounce, execute: tarefa)
            }
        }

        monitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { handler(event) }
        }
        monitorLocal = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { handler(event) }
            return event
        }
    }
}

/// Utilitários de mapeamento de teclas modificadoras.
enum KeyInfo {
    /// Mapeia o keyCode de uma tecla modificadora para a flag de NSEvent correspondente.
    static func flag(deModificador kc: UInt32) -> NSEvent.ModifierFlags? {
        switch Int(kc) {
        case kVK_Command, kVK_RightCommand:   return .command
        case kVK_Option, kVK_RightOption:     return .option
        case kVK_Control, kVK_RightControl:   return .control
        case kVK_Shift, kVK_RightShift:       return .shift
        case kVK_Function:                    return .function
        default:                              return nil
        }
    }

    static func ehModificador(_ kc: UInt32) -> Bool {
        flag(deModificador: kc) != nil
    }

    static func ehTeclaFuncao(_ kc: UInt32) -> Bool {
        let funcoes: Set<Int> = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
            kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
            kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
        ]
        return funcoes.contains(Int(kc))
    }
}

/// Atalhos pré-definidos — somente tecla única.
enum AtalhosPreset {
    static let fn = Atalho(
        tipo: .modificador(keyCode: UInt32(kVK_Function)),
        nome: "Fn")
    static let optDireito = Atalho(
        tipo: .modificador(keyCode: UInt32(kVK_RightOption)),
        nome: "⌥ direito")
    static let cmdDireito = Atalho(
        tipo: .modificador(keyCode: UInt32(kVK_RightCommand)),
        nome: "⌘ direito")
    static let f5 = Atalho(
        tipo: .tecla(keyCode: UInt32(kVK_F5), modifiers: 0),
        nome: "F5")

    // Só tecla única (sem combinações).
    static let todos = [fn, optDireito, cmdDireito, f5]
    static let padrao = optDireito
}
