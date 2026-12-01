import AppKit

// ResumoAula — grava a aula (áudio do sistema + microfone) durante o Zoom, transcreve
// 100% localmente e gera um resumo em PDF no final via API do Gemini (Google).
// Sobe como app de barra de menu (accessory), sem janela principal.

// Instância única: se já houver outro ResumoAula rodando, encerra este antes de montar a UI.
if let bundleID = Bundle.main.bundleIdentifier {
    let meuPID = ProcessInfo.processInfo.processIdentifier
    let jaRodando = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .contains { $0.processIdentifier != meuPID }
    if jaRodando {
        exit(0)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // sem ícone no Dock / sem janela = item de barra de menu
app.run()
