# Spec: VozLivre — v6 Instância Única

> Status: concluída ✅ (LIMPO em 1 iteração, review independente) · Iteração do loop: 1

## Objetivo
Impedir que dois VozLivre rodem ao mesmo tempo. Hoje é possível abrir uma segunda
instância, criando dois ícones na barra de menu e conflito no registro do atalho.

## Escopo
**Dentro:**
- Bloquear segunda instância em dois níveis:
  1. LaunchServices: `LSMultipleInstancesProhibited` no Info.plist.
  2. Código: no bootstrap, antes de montar a UI, se já houver outra instância do mesmo bundle identifier rodando, encerrar imediatamente (não cria segundo ícone).
- Limpeza de duplicatas no script de instalação (encerra qualquer VozLivre rodando, de qualquer caminho, antes de reinstalar).

**Fora:**
- Comunicação entre instâncias / passar foco com janela (app é só barra de menu, nada a focar).

## Comportamento esperado
1. VozLivre já rodando. Usuário tenta abrir outro → o segundo detecta o primeiro e sai sozinho; continua existindo apenas UM ícone na barra de menu.
2. Nenhuma instância rodando → abre normalmente (único ícone, atalho registrado).

## Critérios de aceitação
- [ ] AC1: `swift build -c release` compila sem erros.
- [ ] AC2: `Info.plist` contém `LSMultipleInstancesProhibited` = true.
- [ ] AC3: No bootstrap (`main.swift`), ANTES de criar o `NSApplication`/status item, há checagem que busca instâncias do mesmo `bundleIdentifier` via `NSRunningApplication`, excluindo o processo atual (por `processIdentifier`); se existir outra, o processo encerra (`exit`) sem montar a UI.
- [ ] AC4: Quando é a única instância, o fluxo normal continua (cria status item, registra atalho) — sem regressão.
- [ ] AC5: `scripts/montar-e-instalar.sh` encerra qualquer processo `VozLivre.app/Contents/MacOS/VozLivre` (qualquer caminho) antes de instalar, evitando duplicatas órfãs.

## Restrições do projeto
- [ ] UI/mensagens em Português-BR.
- [ ] macOS 26+, Swift 6, MainActor onde toca UI.
- [ ] Não quebrar v1/v4/v5 (ditado, atalho, tecla única).
- [ ] Sem dependências novas (AppKit apenas).

## Arquivos / áreas prováveis
- `Info.plist` — `LSMultipleInstancesProhibited`.
- `Sources/VozLivre/main.swift` — checagem de instância única no início.
- `scripts/montar-e-instalar.sh` — pkill abrangente.

## Casos de borda
- Duas aberturas quase simultâneas → o segundo a iniciar vê o primeiro e sai (caso de corrida extremo aceitável; LSMultipleInstancesProhibited cobre o caminho do LaunchServices).
- App rodando da pasta `build/` e outra cópia em `/Applications/` → checagem por bundle identifier pega ambos; script mata por nome de processo.

## Verificações automáticas que o review deve rodar
- `cd ~/Documents/vozlivre && swift build -c release` → sem erro.
- Grep: `LSMultipleInstancesProhibited` no Info.plist; `NSRunningApplication`/`processIdentifier` + `exit` no main.swift; pkill abrangente no script.
