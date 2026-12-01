import CoreAudio
import AudioToolbox

/// Observa o volume do dispositivo de saída padrão via CoreAudio (API pública) e
/// alimenta o PillNotifier quando o volume muda.
@MainActor
final class VolumeWatcher {
    static let shared = VolumeWatcher()
    private init() {}

    private var dispositivoAtual: AudioDeviceID = 0
    private var ultimoVolume: Float32 = -1
    private var ouvindo = false

    func iniciar() {
        guard !ouvindo else { return }
        ouvindo = true
        registrarDispositivoPadrao()
    }

    private func registrarDispositivoPadrao() {
        var dispositivo = AudioDeviceID(0)
        var tamanho = UInt32(MemoryLayout<AudioDeviceID>.size)
        var enderecoDispositivo = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &enderecoDispositivo, 0, nil, &tamanho, &dispositivo)
        guard status == noErr, dispositivo != 0 else { return }
        dispositivoAtual = dispositivo

        var enderecoVolume = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(dispositivo, &enderecoVolume) else { return }

        AudioObjectAddPropertyListenerBlock(dispositivo, &enderecoVolume, DispatchQueue.main) { [weak self] _, _ in
            self?.volumeMudou()
        }
    }

    private func volumeMudou() {
        var volume: Float32 = 0
        var tamanho = UInt32(MemoryLayout<Float32>.size)
        var endereco = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(dispositivoAtual, &endereco, 0, nil, &tamanho, &volume)
        guard status == noErr else { return }
        guard abs(volume - ultimoVolume) > 0.001 else { return }
        ultimoVolume = volume

        let porcentagem = Int((volume * 100).rounded())
        PillNotifier.shared.mostrar(icone: porcentagem == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                    titulo: "Volume: \(porcentagem)%")
    }
}
