import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController()
    }

    /// Encerra sem passar pelos destrutores globais do motor de transcrição.
    ///
    /// O backend Metal do ggml aborta ao liberar seus recursos durante `exit()`,
    /// o que gerava um relatório de travamento a cada vez que o app era fechado —
    /// sem nenhum efeito prático, mas assustador e sujando os diagnósticos do Mac.
    /// Como não há nada pendente para gravar além das preferências, sair direto é
    /// seguro.
    func applicationWillTerminate(_ notification: Notification) {
        UserDefaults.standard.synchronize()
        _exit(0)
    }
}
