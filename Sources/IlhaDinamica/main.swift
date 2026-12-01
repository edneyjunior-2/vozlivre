import AppKit

// Ilha Dinâmica — pílula flutuante estilo Dynamic Island pro Mac: controles de mídia,
// notificações de volume/bateria, tudo local. Sobe como app de barra de menu (accessory).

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
app.setActivationPolicy(.accessory)
app.run()
