# Spec: VozLivre — v4 Atalho de Tecla Única

> Status: concluída ✅ (LIMPO em 1 iteração, review independente) · Iteração do loop: 1

## Objetivo
Permitir ativar o ditado com UMA tecla só (sem combinação) — em especial segurar um
modificador (⌥, ⌘, ⌃, Fn) ou apertar uma tecla de função (F1–F12), no estilo "segura
e fala" do Wispr Flow.

## Escopo
**Dentro:**
- Suportar atalho de "tecla única" em dois formatos:
  1. **Tecla normal/função** sozinha (ex.: F5) — sem exigir modificador.
  2. **Modificador isolado segurado** (ex.: ⌥ direito) — detectado por flagsChanged.
- O gravador de atalho ("Gravar novo atalho…") captura ambos: aperta uma tecla de função → vira atalho; segura e solta um modificador sozinho → vira atalho.
- push-to-talk e toggle funcionam com tecla única (modificador: segurar = grava, soltar = transcreve; toggle = aperta liga/desliga).
- Presets de tecla única disponíveis (ex.: "F5", "⌥ direito") além das combinações antigas.
- Persistência do novo formato entre reinícios.

**Fora:**
- Aceitar letra/número/pontuação solta como atalho global (conflita com digitação) — deve ser REJEITADO com orientação.
- Distinção fina de mais de um modificador segurado ao mesmo tempo.

## Comportamento esperado
1. Menu → "Gravar novo atalho…".
2. Para tecla de função: aperta F5 → captura "F5".
3. Para modificador: segura ⌥ (direito) e solta sem apertar outra tecla → captura "⌥ direito".
4. Para letra solta (ex.: "A" sem modificador): a janela avisa que conflita com a digitação e continua aguardando.
5. Combinações com modificador (⌃⌥V) continuam funcionando.
6. O atalho escolhido vale na hora, persiste, e aparece no título do submenu "Atalho (…)".
7. Esc cancela.

## Critérios de aceitação
- [ ] AC1: `swift build -c release` compila sem erros.
- [ ] AC2: O modelo de atalho distingue dois tipos (tecla normal/função com modificadores opcionais; e modificador isolado) — ex.: um enum `TipoAtalho` com casos `.tecla` e `.modificador`.
- [ ] AC3: `HotkeyManager` registra tecla/função via Carbon `RegisterEventHotKey` (modifiers podem ser 0) E registra modificador isolado via monitor de `flagsChanged` (NSEvent global + local), disparando onPressed ao pressionar e onReleased ao soltar a tecla específica (distinguindo a tecla por keyCode).
- [ ] AC4: O gravador captura tecla de função sozinha (keyDown) e modificador isolado (pressionar+soltar sem keyDown intermediário via flagsChanged); uma letra/número/pontuação SEM modificador é rejeitada com aviso e a janela continua aberta.
- [ ] AC5: push-to-talk e toggle funcionam para o tipo modificador isolado (segurar/soltar mapeado em onPressed/onReleased; em toggle, soltar é ignorado) — caminho de código presente e correto.
- [ ] AC6: O atalho (ambos os tipos) é persistido em UserDefaults com discriminador de tipo + keyCode (+ modifiers quando tecla) + nome, e recarregado no início sem se perder.
- [ ] AC7: O nome legível cobre tecla de função (ex.: "F5"), combinação (ex.: "⌃⌥V") e modificador isolado com lado (ex.: "⌥ direito"), e aparece no submenu "Atalho (…)".
- [ ] AC8: `desregistrar` remove tanto o hotkey Carbon quanto os monitores NSEvent, evitando vazamento ao trocar de atalho.

## Restrições do projeto
- [ ] UI/mensagens em Português-BR.
- [ ] macOS 26+, Swift 6 (concorrência estrita); código que toca UI/estado em MainActor; monitores NSEvent usam MainActor.assumeIsolated.
- [ ] Não quebrar v1 (modos/transcrição/injeção/permissões) nem v3 (gravador de combinação).
- [ ] Sem dependências externas novas; AppKit + Carbon apenas.
- [ ] Monitor global de flagsChanged depende da permissão de Acessibilidade já solicitada — não exigir permissão nova além das atuais.

## Arquivos / áreas prováveis
- `Sources/VozLivre/HotkeyManager.swift` — `TipoAtalho`, `Atalho` com tipo, registro dual (Carbon + monitor flagsChanged), mapeamento keyCode→flag, presets de tecla única.
- `Sources/VozLivre/ShortcutRecorder.swift` — captura de tecla de função (keyDown) e modificador isolado (flagsChanged); rejeição de tecla de digitação solta; nome legível.
- `Sources/VozLivre/MenuBarController.swift` — persistência com discriminador de tipo; aplicarAtalho/carregarPreferencias atualizados.

## Casos de borda
- Letra solta sem modificador → rejeitada, janela aberta com aviso.
- Segurar ⌥ e apertar V → vira combinação `.tecla(V, ⌥)`, não modificador isolado.
- Trocar de atalho → monitores/handler antigos removidos (sem disparo fantasma).
- Modificador isolado em toggle → 1ª batida liga, 2ª desliga; soltar não interfere.
- Reabrir o app → tipo e tecla persistem.

## Verificações automáticas que o review deve rodar
- `cd ~/Documents/vozlivre && swift build -c release` → sem erro.
- Grep: `addGlobalMonitorForEvents`/`flagsChanged` presentes; `RegisterEventHotKey` ainda usado; persistência com discriminador de tipo; remoção de monitores em desregistrar.
