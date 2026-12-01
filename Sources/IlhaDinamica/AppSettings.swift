import SwiftUI
import Combine

/// Preferências persistidas do usuário (cor, animações, sons, etc.), disponíveis via
/// @EnvironmentObject nas views SwiftUI.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var corPilula: Color { didSet { salvarCor() } }
    @Published var animacoesAtivas: Bool { didSet { UserDefaults.standard.set(animacoesAtivas, forKey: "animacoesAtivas") } }
    @Published var sonsAtivos: Bool { didSet { UserDefaults.standard.set(sonsAtivos, forKey: "sonsAtivos") } }
    @Published var mostrarControlesMedia: Bool { didSet { UserDefaults.standard.set(mostrarControlesMedia, forKey: "mostrarControlesMedia") } }

    private init() {
        let d = UserDefaults.standard
        animacoesAtivas = d.object(forKey: "animacoesAtivas") as? Bool ?? true
        sonsAtivos = d.object(forKey: "sonsAtivos") as? Bool ?? true
        mostrarControlesMedia = d.object(forKey: "mostrarControlesMedia") as? Bool ?? true

        if let data = d.data(forKey: "corPilula"),
           let cor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data) {
            corPilula = Color(cor)
        } else {
            corPilula = .black
        }
    }

    private func salvarCor() {
        let nsColor = NSColor(corPilula)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: nsColor, requiringSecureCoding: true) {
            UserDefaults.standard.set(data, forKey: "corPilula")
        }
    }
}
