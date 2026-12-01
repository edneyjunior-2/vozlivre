# Spec: VozLivre — v7 Abrir Junto com o Mac (login item)

> Status: concluída ✅ (LIMPO em 1 iteração, review independente) · Iteração do loop: 1

## Objetivo
O VozLivre deve iniciar sozinho quando o Mac liga/faz login, pra ficar sempre pronto
na barra de menu sem o usuário precisar abrir manualmente.

## Escopo
**Dentro:**
- Registrar o app como item de login via `SMAppService` (ServiceManagement, macOS 13+).
- Item de menu liga/desliga "Abrir junto com o Mac", com check refletindo o estado real.
- Ligar automaticamente na primeira execução (default), sem repetir o registro a cada início.
- Tratar erros e o caso "requer aprovação" (Ajustes do Sistema > Itens de Login) com mensagem clara.

**Fora:**
- Agendar horário de início; preferências avançadas.

## Comportamento esperado
1. Primeira execução → app se registra para abrir no login (default ligado).
2. Menu mostra "✓ Abrir junto com o Mac". Clicar alterna (liga/desliga) e persiste no sistema.
3. Reiniciar o Mac → VozLivre aparece na barra de menu automaticamente.
4. Se o macOS exigir aprovação manual, o menu avisa onde aprovar.

## Critérios de aceitação
- [ ] AC1: `swift build -c release` compila sem erros.
- [ ] AC2: Existe um helper (ex.: `LoginItem`) usando `SMAppService.mainApp` com: leitura de status (`status == .enabled`), `register()` e `unregister()`.
- [ ] AC3: O menu tem um item "Abrir junto com o Mac" cujo `state` reflete `SMAppService.mainApp.status == .enabled` (✓ quando ligado) e que alterna o registro ao ser clicado.
- [ ] AC4: Na primeira execução, o app registra o login item automaticamente, controlado por uma flag em `UserDefaults` para não tentar registrar repetidamente nos inícios seguintes.
- [ ] AC5: Erros de `register()`/`unregister()` são capturados (sem crash) e viram mensagem no menu; o caso `.requiresApproval` informa o usuário sobre aprovação em Ajustes.
- [ ] AC6: Sem regressão de v1/v4/v5/v6 (ditado, atalho tecla única, instância única).

## Restrições do projeto
- [ ] UI/mensagens em Português-BR.
- [ ] macOS 26+, Swift 6, MainActor onde toca UI.
- [ ] Só frameworks do sistema (AppKit + ServiceManagement); sem dependências externas.
- [ ] Requer o app instalado em local estável (/Applications) e assinado — já é o caso.

## Arquivos / áreas prováveis
- `Sources/VozLivre/LoginItem.swift` — NOVO: wrapper de SMAppService.
- `Sources/VozLivre/MenuBarController.swift` — item de menu toggle + registro inicial automático.

## Casos de borda
- `register()` lança erro (app translocado/não assinado) → mensagem, sem crash.
- Status `.requiresApproval` → mensagem orientando aprovar em Ajustes > Itens de Login.
- Usuário desliga manualmente → não re-liga sozinho (flag de primeira execução já setada).

## Verificações automáticas que o review deve rodar
- `cd ~/Documents/vozlivre && swift build -c release` → sem erro.
- Grep: `SMAppService` (register/unregister/status) em LoginItem; item "Abrir junto com o Mac" e flag de UserDefaults no MenuBarController.
