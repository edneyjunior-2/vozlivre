import AppKit
import AVFoundation
import CoreGraphics

/// Verificação e solicitação das permissões necessárias: microfone + gravação de tela
/// (esta última é o que permite capturar o áudio do sistema — a aula tocando no Zoom).
enum Permissions {

    // MARK: Microfone

    static var microfoneAutorizado: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func pedirMicrofone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    static func abrirAjustesMicrofone() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Gravação de tela (necessária para o ScreenCaptureKit capturar o áudio do sistema)

    static var gravacaoTelaAutorizada: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Dispara o prompt do sistema na primeira vez; nas seguintes, só reflete o status atual.
    @discardableResult
    static func pedirGravacaoTela() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func abrirAjustesGravacaoTela() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
