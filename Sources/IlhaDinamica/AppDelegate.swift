import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pillWindow: PillWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Sem ícone na barra de menu de propósito — Preferências e Sair ficam
        // acessíveis direto pela própria pílula (menu "•••" quando expandida).
        pillWindow = PillWindowController()
        pillWindow?.mostrar()
        VolumeWatcher.shared.iniciar()
        BatteryWatcher.shared.iniciar()
    }
}
