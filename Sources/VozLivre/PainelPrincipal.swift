import NucleoVoz
import SwiftUI

/// Painel que abre ao clicar no ícone da barra de menu — no lugar do menu de texto.
///
/// Organização em abas, no mesmo espírito de apps como o Tronco: uma faixa de ícones
/// no topo troca o conteúdo, e o rodapé guarda o que é global (ajustes, sair). O
/// objetivo é caber ditado e reunião no mesmo app sem virar um menu de trinta linhas.
struct PainelPrincipal: View {

    enum Aba: String, CaseIterable, Identifiable {
        case ditado, reuniao, vocabulario, ajustes
        var id: String { rawValue }

        var icone: String {
            switch self {
            case .ditado:      return "mic.fill"
            case .reuniao:     return "person.2.wave.2.fill"
            case .vocabulario: return "character.book.closed.fill"
            case .ajustes:     return "slider.horizontal.3"
            }
        }
        var titulo: String {
            switch self {
            case .ditado:      return "Ditado"
            case .reuniao:     return "Reunião"
            case .vocabulario: return "Vocabulário"
            case .ajustes:     return "Ajustes"
            }
        }
    }

    @ObservedObject var estado: EstadoDoApp
    // ObservableObject em vez de @State: no SDK do macOS 27 o @State virou macro,
    // e o plugin dela só vem com o Xcode. Assim o app compila só com as
    // Command Line Tools.
    @StateObject private var selecao = SelecaoDeAba()
    private var aba: Aba {
        get { selecao.aba }
        nonmutating set { selecao.aba = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            cabecalho
            seletorDeAbas
            Divider().padding(.top, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch aba {
                    case .ditado:      AbaDitado(estado: estado)
                    case .reuniao:     AbaReuniao(estado: estado)
                    case .vocabulario: AbaVocabulario(estado: estado)
                    case .ajustes:     AbaAjustes(estado: estado)
                    }
                }
                .padding(16)
            }
            .frame(maxHeight: .infinity)

            Divider()
            rodape
        }
        .frame(width: PainelController.tamanho.width,
               height: PainelController.tamanho.height)
    }

    // MARK: Partes fixas

    private var cabecalho: some View {
        HStack(spacing: 8) {
            Image(systemName: estado.estadoAtual.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(estado.gravando ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("VozLivre").font(.system(size: 13, weight: .semibold))
                Text(estado.mensagem)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var seletorDeAbas: some View {
        HStack(spacing: 4) {
            ForEach(Aba.allCases) { item in
                Button {
                    aba = item
                } label: {
                    Image(systemName: item.icone)
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(aba == item ? Color.accentColor.opacity(0.18) : .clear)
                        )
                        .foregroundStyle(aba == item ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(item.titulo)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.secondary.opacity(0.08)))
        .padding(.horizontal, 12)
    }

    private var rodape: some View {
        HStack(spacing: 8) {
            Button {
                estado.abrirAjustesDoSistema()
            } label: {
                Label("Permissões", systemImage: "lock.shield")
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity)
            }
            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Sair", systemImage: "power")
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(12)
    }
}

// MARK: - Aba: Ditado

private struct AbaDitado: View {
    @ObservedObject var estado: EstadoDoApp

    var body: some View {
        Cartao(titulo: "Atalho") {
            HStack {
                Text(estado.nomeDoAtalho)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                Spacer()
                Button("Trocar…") { estado.gravarNovoAtalho() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            Text(estado.atalhoEhDuploToque
                 ? "Dois toques ligam, dois toques escrevem. Mãos livres."
                 : "Segure para falar e solte para transcrever.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }

        Cartao(titulo: "Atalhos prontos") {
            ForEach(estado.presets, id: \.self) { nome in
                Button {
                    estado.selecionarPreset(nome)
                } label: {
                    HStack {
                        Image(systemName: estado.nomeDoAtalho == nome ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 11))
                            .foregroundStyle(estado.nomeDoAtalho == nome ? Color.accentColor : .secondary)
                        Text(nome).font(.system(size: 12))
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Aba: Reunião

private struct AbaReuniao: View {
    @ObservedObject var estado: EstadoDoApp

    var body: some View {
        Cartao(titulo: "Sobre esta reunião") {
            if !estado.perfis.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.system(size: 10)).foregroundStyle(.secondary)
                    Menu(estado.perfilEmUso.isEmpty ? "Escolher perfil" : estado.perfilEmUso) {
                        ForEach(estado.perfis, id: \.self) { nome in
                            Button(nome) { estado.carregarPerfil(nome) }
                        }
                        Divider()
                        ForEach(estado.perfis, id: \.self) { nome in
                            Button("Excluir “\(nome)”") { estado.excluirPerfil(nome) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .font(.system(size: 11))
                    .fixedSize()
                    Spacer()
                    Button("Abrir pasta") { estado.abrirPastaDePerfis() }
                        .buttonStyle(.link).font(.system(size: 10))
                }
            }

            Text("Com quem você vai falar, o que está em jogo, números que podem ser perguntados. É daqui que saem as sugestões — sem isso o assistente só consegue dizer “verifique com a equipe”.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $estado.briefing)
                .font(.system(size: 11))
                .frame(height: 92)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.10)))
                .overlay(alignment: .topLeading) {
                    if estado.briefing.isEmpty {
                        Text("Ex.: Reunião com a Fazenda Lagoa sobre o módulo de motoristas. Eles querem saber prazo e custo. O contrato atual vence em dezembro.")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Toggle(isOn: $estado.lembrarBriefing) {
                    Text("Manter para a próxima").font(.system(size: 10))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                Button("Salvar como perfil…") { estado.salvarPerfil() }
                    .buttonStyle(.link)
                    .font(.system(size: 10))
                    .disabled(estado.briefing.isEmpty)
                Spacer()
                Text("\(estado.briefing.count)/\(BriefingDaReuniao.limiteDeCaracteres)")
                    .font(.system(size: 9))
                    .foregroundStyle(estado.briefing.count > BriefingDaReuniao.limiteDeCaracteres - 200
                                     ? .orange : .secondary)
            }
        }

        Cartao(titulo: "Modo Reunião") {
            HStack(spacing: 8) {
                Circle()
                    .fill(corDoEstado)
                    .frame(width: 8, height: 8)
                Text(estado.estadoDaReuniao.descricao)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                if estado.reuniaoAtiva {
                    Text(tempoFormatado)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            Text(estado.mensagemDaReuniao)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(isOn: $estado.gravarTela) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Gravar também a tela (vídeo)").font(.system(size: 11))
                    Text("Tela + som do Mac + microfone, salvo ao lado da ata.")
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(estado.reuniaoAtiva || estado.estadoDaReuniao == .gerandoResumo)

            HStack(spacing: 8) {
                if estado.reuniaoAtiva {
                    Button {
                        estado.pausarOuRetomar()
                    } label: {
                        Label(estado.estadoDaReuniao == .pausado ? "Retomar" : "Pausar",
                              systemImage: estado.estadoDaReuniao == .pausado ? "play.fill" : "pause.fill")
                            .font(.system(size: 11))
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        estado.encerrarReuniao()
                    } label: {
                        Label("Encerrar", systemImage: "stop.fill")
                            .font(.system(size: 11))
                            .frame(maxWidth: .infinity)
                    }
                    .tint(.red)
                } else {
                    Button {
                        estado.iniciarReuniao()
                    } label: {
                        Label("Começar a gravar", systemImage: "record.circle")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(estado.estadoDaReuniao == .gerandoResumo)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }

        if !estado.sessoesInterrompidas.isEmpty {
            Cartao(titulo: "⚠️ Gravação não terminada") {
                Text("O app foi fechado antes de transcrever. O áudio está salvo e ainda dá para gerar a ata.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(estado.sessoesInterrompidas.prefix(3), id: \.self) { url in
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.arrow.circlepath")
                            .font(.system(size: 10)).foregroundStyle(.orange)
                        Text(url.lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                        Spacer()
                        Button("Recuperar") { estado.recuperarSessao(url) }
                            .buttonStyle(.link).font(.system(size: 11))
                        Button("Descartar") { estado.descartarSessao(url) }
                            .buttonStyle(.link).font(.system(size: 11)).tint(.red)
                    }
                }

                if estado.espacoDasGravacoes > 0 {
                    Text("Ocupando \(ByteCountFormatter.string(fromByteCount: estado.espacoDasGravacoes, countStyle: .file)) em disco.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }

        Cartao(titulo: "Janela ao vivo") {
            Toggle(isOn: $estado.aoVivoLigado) {
                Text("Transcrever durante a reunião").font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Text("Abre uma janela com o que está sendo falado e sugestões da IA. Arraste para o outro monitor se for compartilhar a tela.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Mostrar/esconder a janela") { estado.alternarJanelaAoVivo() }
                .buttonStyle(.link)
                .font(.system(size: 11))
        }

        Cartao(titulo: "Antes de começar") {
            LinhaDeChecagem(ok: estado.microfoneOK, texto: "Microfone",
                            detalhe: "sua voz") { estado.abrirAjustesMicrofone() }
            LinhaDeChecagem(ok: estado.gravacaoTelaOK, texto: "Áudio do sistema",
                            detalhe: "a voz dos outros") { estado.abrirAjustesGravacaoTela() }
            LinhaDeChecagem(ok: estado.temChaveDaAPI || estado.modoDoResumo == .local,
                            texto: "Resumo por IA",
                            detalhe: estado.modoDoResumo.descricao) { estado.definirChaveDaAPI() }
            LinhaDeChecagem(ok: estado.temChaveDoJEV,
                            texto: "Filtro de perguntas",
                            detalhe: estado.temChaveDoJEV ? "Jev" : "usando o modelo do Mac") {
                estado.definirChaveDoJEV()
            }

            Text("Use fone de ouvido. No alto-falante, a voz dos outros entra também no seu microfone e o resumo atribui falas trocadas.")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        Cartao(titulo: "Resumo") {
            Picker("", selection: $estado.modoDoResumo) {
                Text("Nuvem").tag(ModoResumo.nuvem)
                Text("Local").tag(ModoResumo.local)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(estado.modoDoResumo == .nuvem
                 ? "A transcrição vai para a API do Gemini. Sai do seu Mac."
                 : "Resumo feito no próprio Mac. Nada sai daqui.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if estado.modoDoResumo == .local && !estado.modeloLocalPronto {
                Text("O modelo local ainda não está pronto neste Mac. Se houver chave, o resumo sai pela nuvem automaticamente.")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Abrir pasta dos resumos") { estado.abrirPastaDosResumos() }
                .buttonStyle(.link)
                .font(.system(size: 11))
        }

        if !estado.transcricoesSalvas.isEmpty {
            Cartao(titulo: "Transcrições já gravadas") {
                Text("A transcrição é a parte demorada. Se o resumo falhar, dá para gerar de novo a partir daqui, sem regravar nada.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(estado.transcricoesSalvas.prefix(4), id: \.self) { url in
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text").font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(url.deletingPathExtension().lastPathComponent
                                .replacingOccurrences(of: "_transcricao", with: ""))
                            .font(.system(size: 11, design: .monospaced))
                        Spacer()
                        Button("Resumir") { estado.regerarResumo(url) }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                            .disabled(estado.estadoDaReuniao == .gerandoResumo)
                    }
                }
            }
        }
    }

    private var corDoEstado: Color {
        switch estado.estadoDaReuniao {
        case .ocioso:        return .secondary
        case .gravando:      return .red
        case .pausado:       return .orange
        case .gerandoResumo: return .blue
        }
    }

    private var tempoFormatado: String {
        let t = Int(estado.duracaoDaReuniao)
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }
}

/// Linha de "está pronto?" com indicador e atalho para resolver.
private struct LinhaDeChecagem: View {
    let ok: Bool
    let texto: String
    let detalhe: String
    let acao: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(texto).font(.system(size: 11))
            Text("· \(detalhe)").font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer()
            if !ok {
                Button("Resolver", action: acao)
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
        }
    }
}

// MARK: - Aba: Vocabulário

private struct AbaVocabulario: View {
    @ObservedObject var estado: EstadoDoApp

    var body: some View {
        Cartao(titulo: "Palavras que ele costuma errar") {
            Text("Nomes próprios, jargão do seu trabalho e termos em inglês entram como dica antes de cada transcrição.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("\(estado.termosDoUsuario) termo\(estado.termosDoUsuario == 1 ? "" : "s") seu\(estado.termosDoUsuario == 1 ? "" : "s")")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button("Editar…") { estado.editarVocabulario() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
        }

        Cartao(titulo: "Histórico de ditados") {
            Toggle(isOn: $estado.diarioAtivo) {
                Text("Guardar o que foi ditado").font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Text(estado.diarioAtivo
                 ? "\(estado.ditadosRegistrados) registros em Documentos/VozLivre. Nada sai do seu Mac."
                 : "Desligado. Ligue por alguns dias para descobrir, com dado, o que ele erra.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if estado.ditadosRegistrados > 0 {
                HStack(spacing: 10) {
                    Button("Abrir") { estado.abrirDiario() }
                    Button("Apagar") { estado.apagarDiario() }
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }
        }
    }
}

// MARK: - Aba: Ajustes

private struct AbaAjustes: View {
    @ObservedObject var estado: EstadoDoApp

    private func corDe(_ s: VerificacaoDeSaude.Situacao) -> Color {
        switch s {
        case .bom: return .green
        case .atencao: return .orange
        case .ruim: return .red
        }
    }

    var body: some View {
        Cartao(titulo: "Está tudo funcionando?") {
            Text("Testa de verdade: abre o microfone, transcreve uma amostra e pergunta à IA do resumo. Vale rodar antes de uma reunião.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if estado.verificandoSaude {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text(estado.passoDaVerificacao).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else {
                Button("Verificar agora") { estado.verificarSaude() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11))
            }

            ForEach(estado.itensDeSaude) { item in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: item.situacao.simbolo)
                        .font(.system(size: 11))
                        .foregroundStyle(corDe(item.situacao))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.nome).font(.system(size: 11, weight: .medium))
                        Text(item.situacao.detalhe)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let acao = item.acao {
                        Button("Resolver", action: acao)
                            .buttonStyle(.link).font(.system(size: 10))
                    }
                }
            }
        }

        Cartao(titulo: "Enquanto ouve") {
            Toggle(isOn: $estado.hudAtivo) {
                Text("Mostrar onda de voz na tela").font(.system(size: 12))
            }
            Toggle(isOn: $estado.somAtivo) {
                Text("Aviso sonoro ao ouvir e parar").font(.system(size: 12))
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)

        Cartao(titulo: "Sistema") {
            Toggle(isOn: $estado.abreComOMac) {
                Text("Abrir junto com o Mac").font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack(spacing: 6) {
                Image(systemName: estado.microfoneOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(estado.microfoneOK ? .green : .orange)
                Text("Microfone").font(.system(size: 11))
                Spacer()
                if !estado.microfoneOK {
                    Button("Autorizar") { estado.abrirAjustesMicrofone() }
                        .buttonStyle(.link).font(.system(size: 11))
                }
            }
            HStack(spacing: 6) {
                Image(systemName: estado.acessibilidadeOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(estado.acessibilidadeOK ? .green : .orange)
                Text("Acessibilidade").font(.system(size: 11))
                Spacer()
                if !estado.acessibilidadeOK {
                    Button("Autorizar") { estado.abrirAjustesAcessibilidade() }
                        .buttonStyle(.link).font(.system(size: 11))
                }
            }
        }

        Cartao(titulo: "Diagnóstico") {
            Toggle(isOn: $estado.diagnosticoAtivo) {
                Text("Mostrar teclas detectadas").font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Text("Só para descobrir o que um teclado incomum está enviando.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Peça reutilizada

/// Bloco com título e moldura, como os cartões do painel de referência.
private struct Cartao<Conteudo: View>: View {
    let titulo: String
    @ViewBuilder var conteudo: Conteudo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titulo.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.6)
            VStack(alignment: .leading, spacing: 8) { conteudo }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
        }
    }
}

final class SelecaoDeAba: ObservableObject {
    @Published var aba: PainelPrincipal.Aba = .ditado
}
