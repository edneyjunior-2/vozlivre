import IOKit.ps
import Foundation

/// Observa o estado da bateria via IOKit (API pública) — carregando, desconectou,
/// bateria baixa — e alimenta o PillNotifier.
@MainActor
final class BatteryWatcher {
    static let shared = BatteryWatcher()
    private init() {}

    private var runLoopSource: CFRunLoopSource?
    private var ultimoEstavaCarregando: Bool?
    private var ultimoNivel: Int?
    private var avisoBateriaBaixaFeito = false

    func iniciar() {
        guard runLoopSource == nil else { return }
        let contexto = Unmanaged.passUnretained(self).toOpaque()
        guard let fonte = IOPSNotificationCreateRunLoopSource({ contexto in
            guard let contexto else { return }
            let watcher = Unmanaged<BatteryWatcher>.fromOpaque(contexto).takeUnretainedValue()
            Task { @MainActor in watcher.verificarEstado() }
        }, contexto)?.takeRetainedValue() else { return }

        runLoopSource = fonte
        CFRunLoopAddSource(CFRunLoopGetMain(), fonte, .defaultMode)
        verificarEstado(inicial: true)
    }

    private func verificarEstado(inicial: Bool = false) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let fontes = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let primeira = fontes.first,
              let descricao = IOPSGetPowerSourceDescription(blob, primeira)?.takeUnretainedValue() as? [String: Any] else {
            return
        }

        let carregando = descricao[kIOPSIsChargingKey] as? Bool ?? false
        let nivel = descricao[kIOPSCurrentCapacityKey] as? Int ?? 100
        let noFio = (descricao[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

        defer {
            ultimoEstavaCarregando = carregando
            ultimoNivel = nivel
        }

        guard !inicial else { return } // não notifica no primeiro check, só a partir de mudanças reais

        if carregando != ultimoEstavaCarregando {
            if carregando {
                PillNotifier.shared.mostrar(icone: "bolt.fill", titulo: "Carregando", subtitulo: "\(nivel)%")
            } else if noFio {
                PillNotifier.shared.mostrar(icone: "bolt.slash.fill", titulo: "Totalmente carregada")
            } else {
                PillNotifier.shared.mostrar(icone: "battery.100", titulo: "Desconectado da tomada", subtitulo: "\(nivel)%")
            }
        }

        if nivel <= 20 && !carregando && !avisoBateriaBaixaFeito {
            avisoBateriaBaixaFeito = true
            PillNotifier.shared.mostrar(icone: "battery.25", titulo: "Bateria baixa", subtitulo: "\(nivel)%")
        } else if nivel > 20 || carregando {
            avisoBateriaBaixaFeito = false
        }
    }
}
