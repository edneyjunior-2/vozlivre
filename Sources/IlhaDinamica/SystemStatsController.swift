import Darwin
import Foundation
import IOKit.ps

/// Uso do sistema (CPU, memória, disco, bateria) via APIs públicas do Mach/IOKit —
/// mostrado nos "quadradinhos" da pílula quando não tem mídia tocando.
@MainActor
final class SystemStatsController: ObservableObject {
    static let shared = SystemStatsController()

    @Published var cpu: Double = 0       // 0-100
    @Published var memoria: Double = 0   // 0-100
    @Published var disco: Double = 0     // 0-100
    @Published var bateria: Int = 100    // 0-100

    private var timer: Timer?
    private var cpuAnterior: (usados: UInt64, total: UInt64)?

    private init() {
        atualizar()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.atualizar() }
        }
    }

    private func atualizar() {
        atualizarCPU()
        atualizarMemoria()
        atualizarDisco()
        atualizarBateria()
    }

    // MARK: CPU (host_processor_info — Mach, API pública)

    private func atualizarCPU() {
        var numCpus: natural_t = 0
        var infoArray: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0

        let resultado = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCpus, &infoArray, &infoCount)
        guard resultado == KERN_SUCCESS, let infoArray else { return }

        var usadosTotal: UInt64 = 0
        var total: UInt64 = 0

        for i in 0..<Int(numCpus) {
            let deslocamento = Int(CPU_STATE_MAX) * i
            let usuario = UInt64(infoArray[deslocamento + Int(CPU_STATE_USER)])
            let sistema = UInt64(infoArray[deslocamento + Int(CPU_STATE_SYSTEM)])
            let nice = UInt64(infoArray[deslocamento + Int(CPU_STATE_NICE)])
            let ocioso = UInt64(infoArray[deslocamento + Int(CPU_STATE_IDLE)])
            usadosTotal += usuario + sistema + nice
            total += usuario + sistema + nice + ocioso
        }

        let tamanho = vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.size)
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: Int(bitPattern: infoArray)), tamanho)

        if let anterior = cpuAnterior {
            let deltaUsados = usadosTotal >= anterior.usados ? usadosTotal - anterior.usados : 0
            let deltaTotal = total >= anterior.total ? total - anterior.total : 0
            if deltaTotal > 0 {
                cpu = (Double(deltaUsados) / Double(deltaTotal)) * 100
            }
        }
        cpuAnterior = (usadosTotal, total)
    }

    // MARK: Memória (host_statistics64 — Mach, API pública)

    private func atualizarMemoria() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let resultado = withUnsafeMutablePointer(to: &stats) { ponteiro in
            ponteiro.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard resultado == KERN_SUCCESS else { return }

        let tamanhoPagina = UInt64(getpagesize())
        let usadas = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * tamanhoPagina
        let totalFisica = ProcessInfo.processInfo.physicalMemory
        guard totalFisica > 0 else { return }
        memoria = min(100, (Double(usadas) / Double(totalFisica)) * 100)
    }

    // MARK: Disco (FileManager, API pública)

    private func atualizarDisco() {
        guard let valores = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = valores.volumeTotalCapacity,
              let disponivel = valores.volumeAvailableCapacity,
              total > 0 else { return }
        let usado = total - disponivel
        disco = (Double(usado) / Double(total)) * 100
    }

    // MARK: Bateria (IOKit power source — API pública)

    private func atualizarBateria() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let fontes = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let primeira = fontes.first,
              let descricao = IOPSGetPowerSourceDescription(blob, primeira)?.takeUnretainedValue() as? [String: Any],
              let nivel = descricao[kIOPSCurrentCapacityKey] as? Int else { return }
        bateria = nivel
    }
}
