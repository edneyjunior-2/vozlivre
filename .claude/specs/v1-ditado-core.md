# Spec: VozLivre — v1 Ditado Core

> Status: concluída ✅ (LIMPO em 1 iteração, review independente) · Iteração do loop: 1

## Objetivo
Permitir ditar texto por voz em qualquer app do macOS apertando um atalho de teclado,
sem mensalidade. Substitui o Wispr Flow (que cobra) por uma solução 100% local e gratuita.
O usuário fala Português-BR (com palavras em inglês ocasionais) e o texto aparece onde o
cursor está.

## Escopo
**Dentro (v1):**
- App de barra de menu (sem janela principal / `LSUIElement`).
- Atalho global configurável para iniciar/parar a captação de voz.
- Dois modos de ativação selecionáveis: **push-to-talk** (segura pra falar) e **toggle** (aperta liga / aperta desliga).
- Gravação do microfone e transcrição **on-device** em pt-BR usando o `SpeechAnalyzer`/`SpeechTranscriber` nativo do macOS 26 (offline, sem baixar modelo externo).
- Inserir o texto transcrito no campo em foco via clipboard + Cmd+V, **preservando e restaurando** o clipboard original, e mantendo o texto transcrito como backup no clipboard.
- Feedback visual no ícone da barra de menu indicando estado: ocioso / gravando / transcrevendo.
- Solicitação e verificação das permissões necessárias (Microfone, Acessibilidade).

**Fora (próximas iterações, NÃO nesta):**
- Empacotamento `.dmg` e assinatura (spec v2).
- Troca do engine para Whisper large-v3 / WhisperKit p/ maior precisão em inglês (spec v3).
- Camada de "limpeza" do texto por LLM local (Ollama/Qwen) — fillers, pontuação (spec v4).
- Janela de preferências gráfica rica, histórico de ditados, dicionário custom.

## Comportamento esperado
1. Usuário inicia o app → aparece um ícone na barra de menu (🎙️ ocioso).
2. Na primeira execução, o app pede permissão de Microfone e abre o painel de Acessibilidade, com instruções claras no menu.
3. Usuário posiciona o cursor num campo de texto de qualquer app (Notes, navegador, Slack…).
4. **Modo push-to-talk:** segura o atalho → ícone vira 🔴 (gravando) → fala → solta o atalho → ícone vira ⏳ (transcrevendo) → texto é colado no cursor → ícone volta a 🎙️.
   **Modo toggle:** aperta o atalho → 🔴 grava → fala → aperta de novo → ⏳ → cola → 🎙️.
5. O clipboard que o usuário tinha antes é restaurado após a colagem (com o texto ditado ainda acessível como último item, conforme implementação).
6. O modo de ativação e o atalho são escolhidos num menu na barra de menu.

## Critérios de aceitação
- [ ] AC1: `swift build -c release` compila sem erros no diretório do projeto.
- [ ] AC2: O app sobe como item de barra de menu sem abrir janela (configurado `LSUIElement`/`NSApplication.setActivationPolicy(.accessory)`), e o ícone reflete os 3 estados (ocioso/gravando/transcrevendo) por código verificável.
- [ ] AC3: Existe captura de áudio do microfone via `AVAudioEngine` entregando buffer mono 16 kHz Float32 ao engine de transcrição (caminho de código presente e referenciado).
- [ ] AC4: A transcrição usa a API nativa `SpeechAnalyzer`/`SpeechTranscriber` com locale fixado em `pt_BR`, on-device (sem chamada de rede), com fallback claro se o locale não estiver disponível.
- [ ] AC5: Há um atalho global registrado (via `RegisterEventHotKey`/Carbon ou monitor de eventos) que dispara início/fim da captura; o atalho é configurável e persistido em `UserDefaults`.
- [ ] AC6: Os dois modos (push-to-talk e toggle) existem, são selecionáveis pelo menu, e a escolha é persistida; o código distingue key-down/key-up para push-to-talk.
- [ ] AC7: A inserção de texto coloca o resultado no `NSPasteboard`, dispara Cmd+V via `CGEvent`, e **restaura** o conteúdo anterior do clipboard; a string é normalizada em NFC para acentos do português saírem corretos (ã, ç, é, õ).
- [ ] AC8: As permissões de Microfone (`NSMicrophoneUsageDescription` no Info.plist + request) e Acessibilidade (`AXIsProcessTrustedWithOptions`) são solicitadas/verificadas, com estado exposto ao usuário no menu.

## Restrições do projeto
- [ ] Idioma de toda a UI e mensagens ao usuário: **Português-BR**.
- [ ] Alvo: macOS 26+ (Tahoe), Apple Silicon (M5). Pode usar APIs novas do SpeechAnalyzer.
- [ ] Distribuição futura por `.dmg` fora da App Store → pode usar `CGEvent`/Accessibility (incompatíveis com sandbox); **não** ativar App Sandbox.
- [ ] Transcrição deve ser **on-device / offline** — nenhuma chamada de rede para transcrever (privacidade + custo zero, que é o motivo do projeto).
- [ ] Tratamento de erro: se permissão faltar, microfone indisponível, ou transcrição falhar, mostrar feedback no menu/ícone — nunca falhar silenciosamente.
- [ ] Não usar Electron/Python: app nativo Swift via Swift Package Manager (executável) para gerar `.app` reproduzível por CLI.

## Arquivos / áreas prováveis
- `Package.swift` — manifesto SPM, executável `VozLivre`, target macOS 26.
- `Sources/VozLivre/main.swift` — bootstrap do NSApplication (.accessory).
- `Sources/VozLivre/AppDelegate.swift` — ciclo de vida, monta o NSStatusItem/menu.
- `Sources/VozLivre/MenuBarController.swift` — ícone, estados, itens de menu (modo, atalho, permissões).
- `Sources/VozLivre/HotkeyManager.swift` — atalho global + push-to-talk/toggle.
- `Sources/VozLivre/AudioRecorder.swift` — AVAudioEngine → buffer 16 kHz mono.
- `Sources/VozLivre/Transcriber.swift` — protocolo `TranscriptionEngine` + impl `AppleSpeechEngine` (SpeechAnalyzer).
- `Sources/VozLivre/TextInjector.swift` — clipboard + Cmd+V + restauração + NFC.
- `Sources/VozLivre/Permissions.swift` — mic + accessibility.
- `Info.plist` (ou embutido via linker flags) — `LSUIElement`, `NSMicrophoneUsageDescription`.

## Casos de borda
- Permissão de microfone negada → menu mostra "Microfone bloqueado" e link pros Ajustes.
- Permissão de Acessibilidade ausente → texto não cola; menu avisa e abre o painel.
- Atalho já usado pelo sistema → registro falha; avisar e pedir outro.
- Usuário solta o atalho (push-to-talk) sem ter falado nada → não cola string vazia.
- Locale pt_BR do SpeechTranscriber indisponível → mensagem clara (em vez de crash).
- Clipboard com conteúdo não-texto (imagem) → salvar/restaurar sem corromper.
- Transcrição vazia/silêncio → não dispara Cmd+V.

## Verificações automáticas que o review deve rodar
- `cd ~/Documents/vozlivre && swift build -c release` → deve compilar sem erro (verificação principal de typecheck/build do v1).
- Inspeção do `Package.swift` para confirmar plataforma macOS 26 e ausência de dependências de rede para transcrição.
- Grep para confirmar locale `pt_BR`/`pt-BR` no Transcriber e ausência de URLSession/chamada de rede no caminho de transcrição.
