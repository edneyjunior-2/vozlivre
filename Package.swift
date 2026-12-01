// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "VozLivre",
    platforms: [
        .macOS("26.0")
    ],
    targets: [
        // Cabeçalhos do whisper.cpp expostos ao Swift. A implementação vem das
        // bibliotecas estáticas em Vendor/whisper-lib/lib, linkadas abaixo.
        // Núcleo compartilhado entre o app e os testes. O vocabulário vive aqui para
        // que a suíte de regressão avalie exatamente a lista que o app usa — antes o
        // teste tinha uma cópia fixa e aprovava uma configuração que já não existia.
        .target(
            name: "NucleoVoz",
            path: "Sources/NucleoVoz"
        ),
        .target(
            name: "CWhisper",
            path: "Sources/CWhisper",
            publicHeadersPath: "include"
        ),
        // Transcrição de gravações longas (Modo Reunião): VAD próprio, blocos de até
        // ~28 s e filtro de frases-fantasma. Biblioteca para o app e o teste usarem
        // exatamente o mesmo código.
        .target(
            name: "TranscricaoLonga",
            dependencies: ["CWhisper"],
            path: "Sources/TranscricaoLonga"
        ),
        .executableTarget(
            name: "VozLivre",
            dependencies: ["CWhisper", "NucleoVoz", "TranscricaoLonga"],
            path: "Sources/VozLivre",
            linkerSettings: [
                // Embute o Info.plist no binário (LSUIElement + NSMicrophoneUsageDescription).
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Info.plist",
                    // Motor de transcrição embutido no processo (sem abrir programa externo).
                    "-LVendor/whisper-lib/lib",
                    "-lwhisper", "-lggml", "-lggml-base", "-lggml-cpu",
                    "-lggml-blas", "-lggml-metal", "-lc++"
                ]),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        // Teste de viabilidade do Meeting Mode (mede a cadeia completa de latência).
        // Portão de qualidade: roda áudios de referência e falha se a transcrição piorar.
        .executableTarget(
            name: "TestePDF",
            dependencies: ["NucleoVoz"],
            path: "Sources/TestePDF"
        ),
        .executableTarget(
            name: "TesteReuniao",
            dependencies: ["NucleoVoz"],
            path: "Sources/TesteReuniao"
        ),
        .executableTarget(
            name: "TesteRegressao",
            dependencies: ["CWhisper", "NucleoVoz"],
            path: "Sources/TesteRegressao",
            linkerSettings: [
                .unsafeFlags([
                    "-LVendor/whisper-lib/lib",
                    "-lwhisper", "-lggml", "-lggml-base", "-lggml-cpu",
                    "-lggml-blas", "-lggml-metal", "-lc++"
                ]),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .executableTarget(
            name: "TesteTranscricaoLonga",
            dependencies: ["CWhisper", "NucleoVoz", "TranscricaoLonga"],
            path: "Sources/TesteTranscricaoLonga",
            linkerSettings: [
                .unsafeFlags([
                    "-LVendor/whisper-lib/lib",
                    "-lwhisper", "-lggml", "-lggml-base", "-lggml-cpu",
                    "-lggml-blas", "-lggml-metal", "-lc++"
                ]),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .executableTarget(
            name: "TesteMeeting",
            dependencies: ["CWhisper"],
            path: "Sources/TesteMeeting",
            linkerSettings: [
                .unsafeFlags([
                    "-LVendor/whisper-lib/lib",
                    "-lwhisper", "-lggml", "-lggml-base", "-lggml-cpu",
                    "-lggml-blas", "-lggml-metal", "-lc++"
                ]),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .executableTarget(
            name: "ResumoAula",
            path: "Sources/ResumoAula",
            linkerSettings: [
                // Embute o Info-ResumoAula.plist no binário (LSUIElement + NSMicrophoneUsageDescription).
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Info-ResumoAula.plist"
                ])
            ]
        ),
        // Banco de provas do motor de transcrição (não vai para o app).
        .executableTarget(
            name: "TesteMotor",
            dependencies: ["CWhisper"],
            path: "Sources/TesteMotor",
            linkerSettings: [
                .unsafeFlags([
                    "-LVendor/whisper-lib/lib",
                    "-lwhisper", "-lggml", "-lggml-base", "-lggml-cpu",
                    "-lggml-blas", "-lggml-metal", "-lc++"
                ]),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .executableTarget(
            name: "IlhaDinamica",
            path: "Sources/IlhaDinamica",
            linkerSettings: [
                // Embute o Info-IlhaDinamica.plist no binário (LSUIElement).
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Info-IlhaDinamica.plist"
                ])
            ]
        )
    ]
)
