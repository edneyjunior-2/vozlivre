# Spec: VozLivre — v5 Somente Tecla Única (sem combinação)

> Status: concluída ✅ (LIMPO em 1 iteração, review independente) · Iteração do loop: 1

## Objetivo
O usuário NÃO quer atalho em combinação. O app deve usar tecla única em todo lugar:
padrão, presets e gravador. Nada de ⌃⌥X.

## Escopo
**Dentro:**
- Atalho padrão vira tecla única (⌥ direito).
- Presets só de tecla única (sem combinações): ex. ⌥ direito, ⌘ direito, F5.
- Gravador aceita SOMENTE: uma tecla de função (F1–F20) sozinha, ou um modificador isolado segurado. Rejeita qualquer keyDown com modificador (combinação) e qualquer tecla de digitação.
- Combinação persistida de versões anteriores é descartada na carga (cai no padrão de tecla única).

**Fora:**
- Remover o suporte interno a `.tecla` com modifiers (o tipo continua existindo, só não é mais oferecido/aceito pela UI).

## Comportamento esperado
1. Primeira execução (sem preferência salva) → atalho = ⌥ direito.
2. Submenu "Atalho" lista só teclas únicas.
3. Gravador: F5 sozinho → ok; segurar ⌥ → ok; ⌃⌥V (combinação) → rejeitado com aviso; letra solta → rejeitado.
4. Se havia uma combinação salva de antes, o app ignora e usa ⌥ direito.

## Critérios de aceitação
- [ ] AC1: `swift build -c release` compila sem erros.
- [ ] AC2: `AtalhosPreset.padrao` é uma tecla única (tipo `.modificador` ou `.tecla` com modifiers 0); nenhum item de `AtalhosPreset.todos` é uma combinação (toda `.tecla` tem modifiers == 0).
- [ ] AC3: No gravador, `keyDown` só aceita tecla de função sem modificador; qualquer modificador presente (combinação) é rejeitado com mensagem e a janela continua aberta.
- [ ] AC4: O gravador continua aceitando modificador isolado via flagsChanged (tecla única segurada), e um keyDown durante o segurar NÃO permite que o modificador vire atalho (evita capturar combinação como modificador isolado).
- [ ] AC5: `carregarPreferencias` descarta atalho persistido do tipo `.tecla` com modifiers != 0 (combinação antiga), mantendo o padrão de tecla única.
- [ ] AC6: Nenhuma regressão de v1/v4: modos push-to-talk/toggle, transcrição, injeção, permissões e registro dual (Carbon p/ função, flagsChanged p/ modificador) seguem funcionando.

## Restrições do projeto
- [ ] UI/mensagens em Português-BR.
- [ ] macOS 26+, Swift 6, MainActor onde toca UI.
- [ ] Sem dependências novas (AppKit + Carbon).

## Arquivos / áreas prováveis
- `Sources/VozLivre/HotkeyManager.swift` — `AtalhosPreset` (padrão + lista só de tecla única).
- `Sources/VozLivre/ShortcutRecorder.swift` — `keyDown` rejeita combinação; texto de ajuda atualizado.
- `Sources/VozLivre/MenuBarController.swift` — `carregarPreferencias` descarta combinação antiga.

## Casos de borda
- Combinação salva antiga → descartada, cai no padrão.
- ⌥ segurado + V apertado → não vira atalho (nem combinação, nem ⌥ isolado); usuário solta e tenta de novo.
- F-key + modificador → rejeitado (é combinação).

## Verificações automáticas que o review deve rodar
- `cd ~/Documents/vozlivre && swift build -c release` → sem erro.
- Grep: `AtalhosPreset.padrao`/`todos` sem combinação; `keyDown` rejeitando modificador; `carregarPreferencias` descartando `.tecla` com modifiers != 0.
