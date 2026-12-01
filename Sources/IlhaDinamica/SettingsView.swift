import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @State private var abreComOMac = LoginItem.ativo

    var body: some View {
        Form {
            Section("Aparência") {
                ColorPicker("Cor da pílula", selection: $settings.corPilula)
            }
            Section("Comportamento") {
                Toggle("Animações", isOn: $settings.animacoesAtivas)
                Toggle("Sons", isOn: $settings.sonsAtivos)
                Toggle("Mostrar controles de mídia", isOn: $settings.mostrarControlesMedia)
            }
            Section("Sistema") {
                Toggle("Abrir junto com o Mac", isOn: $abreComOMac)
                    .onChange(of: abreComOMac) { _, novoValor in
                        do {
                            abreComOMac = try LoginItem.definir(novoValor)
                        } catch {
                            abreComOMac = LoginItem.ativo
                        }
                    }
            }
            Section("Teste") {
                Button("Mostrar notificação de teste") {
                    PillNotifier.shared.mostrar(icone: "bell.fill", titulo: "Notificação de teste", subtitulo: "Tudo funcionando!")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380, height: 340)
    }
}
