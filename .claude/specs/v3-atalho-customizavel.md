# Spec: VozLivre — v3 Atalho Customizável

> Status: concluída ✅ (LIMPO em 1 iteração, review independente) · Iteração do loop: 1

## Objetivo
Deixar o usuário definir o PRÓPRIO atalho de fala — pressionando a combinação de teclas
que quiser — em vez de ficar preso aos 3 presets atuais.

## Escopo
**Dentro:**
- Item de menu "Gravar novo atalho…" que abre uma janelinha de captura.
- A janela captura a próxima combinação de teclas pressionada e a adota como atalho.
- O atalho customizado é registrado imediatamente (push-to-talk e toggle continuam funcionando) e persiste entre reinícios.
- Os 3 presets continuam disponíveis como atalho rápido.
- Validação: exige ao menos um modificador (⌃, ⌥ ou ⌘) para evitar capturar uma tecla solta que conflite com digitação normal.

**Fora:**
- Captura de teclas modificadoras isoladas (ex.: segurar só Fn) — fica para depois.
- Detecção de conflito com atalhos de outros apps além do retorno de erro do registro do sistema.

## Comportamento esperado
1. Usuário clica no ícone → "Gravar novo atalho…".
2. Abre uma janela pequena, ao centro, à frente: "Pressione a nova combinação… (ou Esc para cancelar)".
3. Usuário pressiona, ex., ⌃⌥V. A janela mostra a combinação capturada e fecha.
4. O novo atalho passa a valer na hora e fica marcado no submenu "Atalho (…)".
5. Se a combinação não tiver modificador válido, a janela avisa e continua aguardando.
6. Esc cancela sem mudar nada.
7. Reabrir o app mantém o atalho customizado escolhido.

## Critérios de aceitação
- [ ] AC1: `swift build -c release` compila sem erros.
- [ ] AC2: Existe um item de menu "Gravar novo atalho…" que, ao ser acionado, abre uma janela de captura (`NSWindow`) trazida à frente com o app ativado.
- [ ] AC3: A janela captura `keyDown`, lê `keyCode` e `modifierFlags`, e converte os modificadores do AppKit para a máscara Carbon (cmdKey/optionKey/controlKey/shiftKey) — caminho de código presente e correto.
- [ ] AC4: Combinação sem ao menos um modificador entre ⌃/⌥/⌘ é rejeitada (não vira atalho); a janela permanece aguardando com aviso. Esc fecha a janela sem alterar o atalho.
- [ ] AC5: Ao capturar uma combinação válida, o novo `Atalho` (keyCode + modifiers + nome legível, ex.: "⌃⌥V") é registrado via `HotkeyManager.registrar` e a janela fecha; se o registro falhar (atalho em uso pelo sistema), o menu informa.
- [ ] AC6: O atalho customizado é persistido em `UserDefaults` por keyCode + modifiers + nome, e recarregado no próximo início (não some ao reabrir o app).
- [ ] AC7: O nome legível do atalho é gerado a partir dos modificadores + tecla (símbolos ⌃⌥⌘⇧ e nome da tecla; "Espaço" para a barra de espaço) e aparece no título do submenu "Atalho (…)".

## Restrições do projeto
- [ ] Toda a UI/mensagens em Português-BR.
- [ ] macOS 26+, Swift 6 (concorrência estrita) — código MainActor onde toca UI.
- [ ] Não quebrar os comportamentos da v1 (modos, transcrição, injeção, permissões).
- [ ] Sem dependências externas novas; AppKit + Carbon apenas.

## Arquivos / áreas prováveis
- `Sources/VozLivre/ShortcutRecorder.swift` — NOVO: janela + captura + conversão de modificadores + geração de nome.
- `Sources/VozLivre/MenuBarController.swift` — item de menu "Gravar novo atalho…", persistência estendida (keyCode+modifiers), aplicar o atalho capturado.
- `Sources/VozLivre/HotkeyManager.swift` — reutiliza `registrar(_:)`; eventualmente helper de nome.

## Casos de borda
- Combinação sem modificador → rejeitada, janela continua aberta com aviso.
- Esc → cancela, mantém o atalho anterior.
- Atalho capturado já usado pelo sistema → `registrar` retorna false → menu avisa e mantém o anterior.
- Fechar a janela pelo X → cancela sem alterar.
- Reabrir o app → atalho customizado persiste.

## Verificações automáticas que o review deve rodar
- `cd ~/Documents/vozlivre && swift build -c release` → sem erro.
- Grep confirmando conversão AppKit→Carbon dos modificadores e persistência de keyCode+modifiers em UserDefaults.
