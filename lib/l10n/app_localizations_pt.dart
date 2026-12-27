// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get appTitle => 'Sépia';

  @override
  String get appAppearance => 'Configurações';

  @override
  String get appAppearanceDescription =>
      'Tema, idioma, sincronização e leitura em voz alta. O botão no fim salva tudo o que está nesta tela.';

  @override
  String get theme => 'Tema';

  @override
  String get light => 'Claro';

  @override
  String get system => 'Sistema';

  @override
  String get dark => 'Escuro';

  @override
  String get amoled => 'AMOLED';

  @override
  String get language => 'Idioma';

  @override
  String get portugueseBrazil => 'Português (Brasil)';

  @override
  String get english => 'English';

  @override
  String get primaryColor => 'Cor principal';

  @override
  String get lightThemeBackground => 'Fundo do tema claro';

  @override
  String get darkThemeBackground => 'Fundo do tema escuro';

  @override
  String get readerThemeHint =>
      'As cores de leitura são independentes, exceto quando “Seguir tema do app” está ativo nos ajustes de leitura.';

  @override
  String get autoHideReaderControls => 'Ocultar controles durante a leitura';

  @override
  String get autoHideReaderControlsDescription =>
      'No modo leitura, oculta os controles após alguns instantes ou ao rolar. Toque no topo para exibi-los.';

  @override
  String get saveAppearance => 'Salvar';

  @override
  String get readerSettings => 'Ajustes de leitura';

  @override
  String get readerSettingsDescription =>
      'Os ajustes são usados em todos os documentos.';

  @override
  String get followAppTheme => 'Seguir tema do app';

  @override
  String get followAppThemeDescription =>
      'Usa as superfícies e cores de texto atuais do app durante a leitura.';

  @override
  String get presets => 'Tema';

  @override
  String get presetsLight => 'Claros';

  @override
  String get presetsDark => 'Escuros';

  @override
  String get sepiaPreset => 'Sépia';

  @override
  String get artifactPreset => 'Artifact';

  @override
  String get paperPreset => 'Papel';

  @override
  String get nightPreset => 'Noite';

  @override
  String get parchmentPreset => 'Pergaminho';

  @override
  String get creamPreset => 'Creme';

  @override
  String get greyPreset => 'Cinza';

  @override
  String get mintPreset => 'Menta';

  @override
  String get skyPreset => 'Céu';

  @override
  String get inkPreset => 'Tinta';

  @override
  String get solarizedPreset => 'Solarizado';

  @override
  String get nordPreset => 'Nord';

  @override
  String get font => 'Fonte';

  @override
  String get systemFont => 'Sistema';

  @override
  String get size => 'Tamanho';

  @override
  String get lineHeight => 'Entrelinha';

  @override
  String get pageWidth => 'Largura da página';

  @override
  String get readerBackground => 'Fundo da leitura';

  @override
  String get textColor => 'Cor do texto';

  @override
  String get applyReading => 'Aplicar na leitura';

  @override
  String get hexColor => 'Cor hexadecimal';

  @override
  String get invalidHexColor => 'Informe seis dígitos hexadecimais (0–9, A–F).';

  @override
  String get cancel => 'Cancelar';

  @override
  String get apply => 'Aplicar';

  @override
  String get newLabel => 'Novo';

  @override
  String get appearance => 'Configurações';

  @override
  String get importLabel => 'Importar';

  @override
  String get newDocument => 'Novo documento';

  @override
  String get libraryHero => 'Sua biblioteca, no seu ritmo.';

  @override
  String get libraryHeroDescription =>
      'Leia sem ruído. Escreva sem sair daqui.';

  @override
  String get showLibraryIntro => 'Mostrar apresentação da biblioteca';

  @override
  String get showLibraryIntroHint =>
      'Exibe o cartão de boas-vindas na tela inicial, em todos os layouts.';

  @override
  String get documentSearch => 'Buscar no documento';

  @override
  String get documentSearchPrevious => 'Ocorrência anterior';

  @override
  String get documentSearchNext => 'Próxima ocorrência';

  @override
  String documentSearchCount(int current, int total) {
    return '$current de $total ocorrências';
  }

  @override
  String get librarySearch => 'Buscar…';

  @override
  String get clearLibrarySearch => 'Limpar busca da biblioteca';

  @override
  String get moveSelection => 'Mover itens selecionados…';

  @override
  String get searchHint => 'Buscar por título ou conteúdo…';

  @override
  String get importFiles => 'Importar arquivos';

  @override
  String get importFolder => 'Importar pasta';

  @override
  String get compatibleFilesOnly =>
      'Somente arquivos de texto e código compatíveis serão adicionados.';

  @override
  String get newFolder => 'Nova pasta';

  @override
  String get folderName => 'Nome da pasta';

  @override
  String get folderNameHint => 'Fics para ler';

  @override
  String get renameFolder => 'Renomear pasta';

  @override
  String get renameDocument => 'Renomear arquivo';

  @override
  String get rename => 'Renomear';

  @override
  String get actionsLabel => 'Ações';

  @override
  String get root => 'Raiz da biblioteca';

  @override
  String expandFolder(String folder) {
    return 'Mostrar subpastas de $folder';
  }

  @override
  String collapseFolder(String folder) {
    return 'Ocultar subpastas de $folder';
  }

  @override
  String get moveTo => 'Mover para…';

  @override
  String get moveDocument => 'Mover documento';

  @override
  String get openFolder => 'Abrir pasta';

  @override
  String get noCompatibleFiles =>
      'Nenhum arquivo compatível foi encontrado nesta pasta.';

  @override
  String folderCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pastas',
      one: '1 pasta',
      zero: 'nenhuma pasta',
    );
    return '$_temp0';
  }

  @override
  String folderContents(int files, int folders) {
    String _temp0 = intl.Intl.pluralLogic(
      files,
      locale: localeName,
      other: '$files arquivos',
      one: '1 arquivo',
    );
    String _temp1 = intl.Intl.pluralLogic(
      folders,
      locale: localeName,
      other: '$folders pastas',
      one: '1 pasta',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String folderImported(int imported, int skipped) {
    return '$imported arquivos compatíveis importados · $skipped ignorados';
  }

  @override
  String filesImported(int imported, int skipped) {
    return '$imported arquivos importados · $skipped ignorados';
  }

  @override
  String get dropFilesHere => 'Solte os arquivos para importar';

  @override
  String get dropFilesHint =>
      'Markdown, texto ou código · até 5 MB por arquivo';

  @override
  String get libraryTitle => 'Biblioteca';

  @override
  String get results => 'Resultados';

  @override
  String fileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count arquivos',
      one: '1 arquivo',
      zero: 'nenhum arquivo',
    );
    return '$_temp0';
  }

  @override
  String get nextReading => 'Sua próxima leitura começa aqui';

  @override
  String get nothingFound => 'Nada encontrado';

  @override
  String get emptyLibraryHelp =>
      'Crie um Markdown ou importe um arquivo de texto.';

  @override
  String get emptySearchHelp => 'Tente buscar outro termo.';

  @override
  String get fileName => 'Nome do arquivo';

  @override
  String get fileNameHint => 'Minhas anotações';

  @override
  String get format => 'Formato';

  @override
  String get markdownFormat => 'Markdown (.md)';

  @override
  String get plainTextFormat => 'Texto simples (.txt)';

  @override
  String get create => 'Criar';

  @override
  String importedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count arquivos importados.',
      one: '1 arquivo importado.',
    );
    return '$_temp0';
  }

  @override
  String importFailed(String error) {
    return 'Não foi possível importar: $error';
  }

  @override
  String get exported => 'Arquivo exportado.';

  @override
  String get exportSelectionFailed =>
      'Não foi possível exportar os arquivos selecionados.';

  @override
  String exportFailed(String error) {
    return 'Não foi possível exportar: $error';
  }

  @override
  String get deleteFileQuestion => 'Excluir arquivo?';

  @override
  String deleteFileDescription(String filename) {
    return '“$filename” será removido da biblioteca.';
  }

  @override
  String get delete => 'Excluir';

  @override
  String get favorite => 'Favoritar';

  @override
  String get unfavorite => 'Desfavoritar';

  @override
  String get exportLabel => 'Exportar';

  @override
  String get emptyDocument => 'Documento vazio — toque para começar.';

  @override
  String wordCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count palavras',
      one: '1 palavra',
    );
    return '$_temp0';
  }

  @override
  String get now => 'agora';

  @override
  String minutesAgo(int count) {
    return 'há $count min';
  }

  @override
  String hoursAgo(int count) {
    return 'há $count h';
  }

  @override
  String daysAgo(int count) {
    return 'há $count d';
  }

  @override
  String get documentNotFound => 'Documento não encontrado.';

  @override
  String get untitled => 'Sem título';

  @override
  String get readingSettings => 'Ajustes de leitura';

  @override
  String get readingMode => 'Modo leitura';

  @override
  String get editorLabel => 'EDITOR';

  @override
  String get readingLabel => 'LEITURA';

  @override
  String get startWriting => 'Comece a escrever…';

  @override
  String get edit => 'Editar';

  @override
  String get preview => 'Visualizar';

  @override
  String get undoSession => 'Desfazer · histórico desta sessão';

  @override
  String get redoSession => 'Refazer · histórico desta sessão';

  @override
  String get heading => 'Título';

  @override
  String get bold => 'Negrito';

  @override
  String get italic => 'Itálico';

  @override
  String get quote => 'Citação';

  @override
  String get list => 'Lista';

  @override
  String get code => 'Código';

  @override
  String get link => 'Link';

  @override
  String get horizontalRule => 'Linha';

  @override
  String get textPlaceholder => 'texto';

  @override
  String get codePlaceholder => 'código';

  @override
  String readingMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count min de leitura',
      one: '1 min de leitura',
    );
    return '$_temp0';
  }

  @override
  String get backToLibrary => 'Voltar à biblioteca';

  @override
  String get adjustments => 'Ajustes';

  @override
  String get exitReadingMode => 'Sair do modo leitura';

  @override
  String get addBookmark => 'Marcar esta posição';

  @override
  String get bookmarkAdded => 'Marcador adicionado';

  @override
  String get bookmarks => 'Marcadores';

  @override
  String get bookmarksEmpty =>
      'Nenhum marcador ainda. Toque no ícone de marcador na barra de leitura para guardar onde você parou.';

  @override
  String get removeBookmark => 'Remover marcador';

  @override
  String get goToBookmark => 'Ir para o marcador';

  @override
  String get syncSection => 'Sincronização';

  @override
  String get syncWithServer => 'Sincronizar com o servidor';

  @override
  String get syncWithServerDescription =>
      'Mantém a biblioteca igual em todos os aparelhos que abrem este servidor.';

  @override
  String get syncServerAddress => 'Endereço do servidor';

  @override
  String get syncServerAddressHint =>
      'Vazio: usar o endereço de onde o app foi aberto';

  @override
  String get syncTestConnection => 'Testar conexão';

  @override
  String get syncTesting => 'Testando…';

  @override
  String get syncTestOkSimple => 'Conectado. O servidor respondeu normalmente.';

  @override
  String syncTestOk(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Conectado. $count documentos no servidor.',
      one: 'Conectado. 1 documento no servidor.',
    );
    return '$_temp0';
  }

  @override
  String syncTestFailed(String error) {
    return 'Falhou: $error';
  }

  @override
  String get syncTestErrorMissingAddress => 'Informe o endereço do servidor';

  @override
  String get syncTestErrorInvalidUrl => 'URL inválida';

  @override
  String get syncTestErrorUnexpectedResponse => 'Resposta inesperada';

  @override
  String get syncTestErrorTimeout => 'Tempo esgotado ao contatar o servidor';

  @override
  String get syncOff => 'Sincronização desligada';

  @override
  String get syncNever => 'Ainda não sincronizado';

  @override
  String syncLast(String time) {
    return 'Última sincronização: $time';
  }

  @override
  String get syncDisabledTitle => 'Desligar a sincronização';

  @override
  String get syncDisabledBody =>
      'A partir de agora este aparelho para de enviar e receber mudanças. A biblioteca que está aqui continua inteira, aconteça o que acontecer.\n\nFalta decidir o que fazer com a cópia que já está no servidor:\n\n• Manter no servidor — a cópia fica lá, intacta. Outros aparelhos que sincronizam continuam com ela, e se você religar a sincronização aqui as duas partes voltam a se juntar.\n\n• Apagar do servidor — a cópia do servidor é esvaziada agora. Os outros aparelhos que sincronizam vão receber essa exclusão e ficar sem esses documentos também. Este aparelho não perde nada.';

  @override
  String get syncKeepOnServer => 'Manter no servidor';

  @override
  String get syncWipeFromServer => 'Apagar do servidor';

  @override
  String get saveFailed =>
      'Não foi possível salvar o documento. O texto continua aberto aqui.';

  @override
  String get libraryUnreadable =>
      'Não foi possível ler a biblioteca salva neste aparelho. Uma cópia dela foi guardada e a biblioteca foi recriada.';

  @override
  String get syncWipeFailed =>
      'Sincronização desligada, mas não foi possível apagar a cópia no servidor. Ela continua lá.';

  @override
  String get syncWipeDone => 'Cópia do servidor apagada.';

  @override
  String get syncPullDone => 'Biblioteca sincronizada com o servidor.';

  @override
  String get syncPullPartial =>
      'A sincronização foi parcial. Alguns dados não foram sincronizados.';

  @override
  String get syncPullFailed =>
      'Não foi possível falar com o servidor. Sua biblioteca local está intacta.';

  @override
  String get syncPullDisabled =>
      'A sincronização está desligada. Ligue nas configurações para usar este gesto.';

  @override
  String deleteFolderTitle(String name) {
    return 'Excluir “$name”?';
  }

  @override
  String get deleteFolderEmptyBody => 'A pasta está vazia. Ela será excluída.';

  @override
  String deleteFolderBody(int documents, int subfolders) {
    String _temp0 = intl.Intl.pluralLogic(
      documents,
      locale: localeName,
      other: '$documents documentos',
      one: '1 documento',
    );
    String _temp1 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: '$subfolders subpastas',
      one: '1 subpasta',
      zero: 'nenhuma subpasta',
    );
    return 'Isto exclui também $_temp0 e $_temp1. Não dá para desfazer.';
  }

  @override
  String folderDeleted(String name) {
    return '“$name” foi excluída.';
  }

  @override
  String unsupportedBinaryFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count arquivos foram recusados: não são texto (por exemplo .docx ou .pdf).',
      one: '1 arquivo foi recusado: não é texto (por exemplo .docx ou .pdf).',
    );
    return '$_temp0';
  }

  @override
  String get ttsSection => 'Leitura em voz alta';

  @override
  String get ttsEnable => 'Ativar a leitura em voz alta';

  @override
  String get ttsEnableDescription =>
      'Adiciona um botão de ouvir no modo leitura.';

  @override
  String get ttsEngineSystem => 'Voz do sistema';

  @override
  String get ttsEngineSystemDescription =>
      'Ultra leve: usa a voz que o Android ou o navegador já tem. Não baixa nada, não ocupa espaço e funciona offline.';

  @override
  String get ttsEngineNeural => 'Voz neural no aparelho';

  @override
  String get ttsEngineNeuralDescription =>
      'Vozes que rodam offline no próprio aparelho, sem enviar o texto a um servidor. É preciso baixar uma voz; o desempenho depende do modelo e do aparelho.';

  @override
  String get ttsVoice => 'Voz';

  @override
  String get ttsVoiceAuto => 'Escolher automaticamente';

  @override
  String get ttsRate => 'Velocidade';

  @override
  String get ttsPitch => 'Tom';

  @override
  String get ttsPreview => 'Ouvir uma amostra';

  @override
  String get ttsPreviewText => 'Esta é a voz que vai ler seus documentos.';

  @override
  String get ttsNoVoices => 'Nenhuma voz encontrada neste aparelho.';

  @override
  String get ttsLoadingVoices => 'Procurando vozes…';

  @override
  String get ttsPreparing => 'Preparando a voz…';

  @override
  String get ttsListen => 'Ouvir';

  @override
  String get ttsChooseChapter => 'Ouvir a partir de';

  @override
  String get ttsWholeDocument => 'Ler o documento inteiro';

  @override
  String get ttsNoChapters =>
      'Este documento não tem capítulos (#/##), então dá para ouvir ele inteiro.';

  @override
  String ttsChapterCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count capítulos',
      one: '1 capítulo',
    );
    return '$_temp0';
  }

  @override
  String get ttsFromHere => 'Começar de onde parei';

  @override
  String get ttsStop => 'Parar';

  @override
  String get ttsPause => 'Pausar';

  @override
  String get ttsResume => 'Continuar';

  @override
  String get ttsPrevious => 'Trecho anterior';

  @override
  String get ttsNext => 'Próximo trecho';

  @override
  String get ttsLanguageUnavailable =>
      'O modelo de voz ativo não oferece o idioma escolhido.';

  @override
  String ttsFailed(String error) {
    return 'A leitura em voz alta falhou: $error';
  }

  @override
  String get ttsNothingToRead => 'Não há texto para ler nesta parte.';

  @override
  String ttsProgress(int current, int total) {
    return '$current de $total';
  }

  @override
  String get viewerSource => 'Código';

  @override
  String get viewerPreview => 'Prévia';

  @override
  String get appearanceSection => 'Aparência';

  @override
  String editSectionPosition(int current, int total) {
    return '$current/$total';
  }

  @override
  String get editSectionHint =>
      'Documento grande: o editor carrega uma parte por vez para não travar. O documento inteiro continua salvo e o modo leitura mostra tudo.';

  @override
  String get editSectionPrevious => 'Parte anterior';

  @override
  String get editSectionNext => 'Próxima parte';

  @override
  String get editSectionChoose => 'Escolher a parte';

  @override
  String get editWholeDocument =>
      'Desligar a edição por capítulo (vale para todos os documentos)';

  @override
  String editSectionPart(String number) {
    return 'Parte $number';
  }

  @override
  String get ttsEngineNeuralUnavailableWeb =>
      'Vozes neurais locais requerem o aplicativo nativo. No navegador, use a voz do sistema ou TTS remoto.';

  @override
  String get ttsManageVoices => 'Baixar vozes';

  @override
  String get ttsVoicesTitle => 'Vozes';

  @override
  String get ttsVoicesDescription =>
      'Baixe modelos opcionais para ouvir offline. Remova quando quiser.';

  @override
  String get ttsVoiceInstall => 'Baixar';

  @override
  String get ttsVoiceRemove => 'Remover';

  @override
  String get ttsVoiceInstalled => 'Instalada';

  @override
  String get ttsVoiceUse => 'Usar';

  @override
  String get ttsVoiceInUse => 'Em uso';

  @override
  String ttsVoiceDownloading(int percent) {
    return 'Baixando… $percent%';
  }

  @override
  String get ttsVoiceCancel => 'Cancelar';

  @override
  String ttsVoiceSize(int size) {
    return '$size MB';
  }

  @override
  String ttsVoiceInstallFailed(String error) {
    return 'Não deu para baixar a voz: $error';
  }

  @override
  String ttsVoiceRemoveConfirm(String name) {
    return 'Remover “$name”? Os arquivos saem do aparelho e dá para baixar de novo depois.';
  }

  @override
  String get ttsVoiceHeavy =>
      'Modelo grande: precisa de bastante espaço e memória. Em aparelho mais fraco, prefira as vozes Piper.';

  @override
  String get ttsNoNeuralVoice => 'Nenhuma voz neural instalada ainda.';

  @override
  String get ttsTierLight => 'Leve';

  @override
  String get ttsTierBest => 'Multilíngue';

  @override
  String get ttsTierLightHint =>
      'Piper · modelos menores, com menor uso de memória';

  @override
  String get ttsTierBestHint =>
      'Kokoro · um modelo com várias vozes e idiomas; exige mais espaço e memória';

  @override
  String get ttsFellBackToSystem =>
      'Não foi possível usar a voz escolhida; lendo com a voz do sistema.';

  @override
  String get ttsVoiceQueued => 'Na fila…';

  @override
  String ttsVoiceCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count vozes',
      one: '1 voz',
    );
    return '$_temp0';
  }

  @override
  String get unsavedTitle => 'Sair sem salvar?';

  @override
  String get unsavedBody => 'Você mudou algo aqui e ainda não salvou.';

  @override
  String get unsavedSaveAndLeave => 'Salvar e sair';

  @override
  String get unsavedDiscard => 'Sair sem salvar';

  @override
  String get interfaceScale => 'Tamanho da interface';

  @override
  String get interfaceScaleDescription =>
      'Deixa tudo maior ou menor: textos, botões e espaçamentos.';

  @override
  String get interfaceScaleReset => 'Voltar ao padrão';

  @override
  String get updateSection => 'Atualizações';

  @override
  String get updateCheckAutomatically => 'Procurar atualizações ao abrir';

  @override
  String get updateCheckAutomaticallyDescription =>
      'Consulta as releases no GitHub quando há internet. Nada é baixado sozinho.';

  @override
  String updateAvailable(String version) {
    return 'Sépia $version disponível';
  }

  @override
  String updateCurrent(String version) {
    return 'Você está na versão $version, a mais recente.';
  }

  @override
  String get updateCheckNow => 'Procurar agora';

  @override
  String get updateChecking => 'Procurando…';

  @override
  String updateFailed(String error) {
    return 'Não deu para consultar as atualizações: $error';
  }

  @override
  String get updateOpen => 'Ver a release';

  @override
  String get updateDownload => 'Baixar APK';

  @override
  String get updateLater => 'Agora não';

  @override
  String get updateWebHint =>
      'Esta é a versão web: quem atualiza é o servidor que a hospeda.';

  @override
  String get updateNotes => 'Novidades';

  @override
  String voiceDownloadRunning(String name, int percent) {
    return 'Baixando $name · $percent%';
  }

  @override
  String voiceDownloadQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'mais $count na fila',
      one: 'mais 1 na fila',
    );
    return '$_temp0';
  }

  @override
  String get voiceDownloadBackgroundHint =>
      'Pode fechar as configurações: o download continua enquanto o app estiver aberto.';

  @override
  String updateOpenFailed(String url) {
    return 'Não foi possível abrir o link. Ele é: $url';
  }

  @override
  String updateInstalled(String version) {
    return 'Versão $version instalada.';
  }

  @override
  String get chapterNavigation => 'Capítulos';

  @override
  String get chapterNavigationHere => 'Continuar lendo daqui';

  @override
  String get chapterSeparatorToggle => 'Editar por capítulo';

  @override
  String get clearSelection => 'Limpar seleção';

  @override
  String selectionCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count selecionados',
      one: '1 selecionado',
    );
    return '$_temp0';
  }

  @override
  String get deleteSelectionTitle => 'Excluir os itens selecionados?';

  @override
  String deleteSelectionBody(int documents, int folders) {
    String _temp0 = intl.Intl.pluralLogic(
      documents,
      locale: localeName,
      other: '$documents documentos',
      one: '1 documento',
      zero: 'nenhum documento',
    );
    String _temp1 = intl.Intl.pluralLogic(
      folders,
      locale: localeName,
      other: '$folders pastas',
      one: '1 pasta',
      zero: 'nenhuma pasta',
    );
    return 'Isto remove $_temp0 e $_temp1, junto com tudo que as pastas contêm. Não dá para desfazer.';
  }

  @override
  String exportedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count arquivos exportados.',
      one: '1 arquivo exportado.',
      zero: 'Nada para exportar.',
    );
    return '$_temp0';
  }

  @override
  String get libraryLayout => 'Layout da biblioteca';

  @override
  String get layoutStandard => 'Padrão';

  @override
  String get layoutGrid => 'Grade compacta';

  @override
  String get layoutList => 'Lista compacta';

  @override
  String get librarySort => 'Ordenar biblioteca';

  @override
  String get sortRecent => 'Recentes (favoritos primeiro)';

  @override
  String get sortName => 'Nome';

  @override
  String get sortCreated => 'Data de criação';

  @override
  String get sortEdited => 'Última edição';

  @override
  String get sortOpened => 'Última abertura';

  @override
  String get sortSize => 'Tamanho';

  @override
  String get sortType => 'Tipo de arquivo';

  @override
  String get sortAscending => 'Crescente';

  @override
  String get sortDescending => 'Decrescente';

  @override
  String get keepScreenOn => 'Manter a tela ligada durante a leitura';

  @override
  String get keepScreenOnHint =>
      'Impede o bloqueio automático enquanto o leitor estiver aberto.';

  @override
  String get customTheme => 'Personalizado';

  @override
  String get editMyColors => 'Editar minhas cores';

  @override
  String get charcoalPreset => 'Carvão';

  @override
  String get rosePreset => 'Rosa suave';

  @override
  String get olivePreset => 'Oliva';

  @override
  String get importFont => 'Importar fonte (.ttf / .otf)';

  @override
  String get importFontHint =>
      'Use fontes que você tem direito de usar, como Bookerly, Georgia ou Michelangelus. Salvas só neste aparelho.';

  @override
  String get fontImportError =>
      'Não foi possível carregar essa fonte (limite de 5 MB).';

  @override
  String get copyDocument => 'Copiar documento inteiro';

  @override
  String get copiedDocument => 'Documento copiado';

  @override
  String get copyFailed => 'Não foi possível copiar. Tente exportar o arquivo.';

  @override
  String get serverToken => 'Token do servidor (opcional)';

  @override
  String get cliEnabled => 'Permitir acesso pela CLI';

  @override
  String get serverConfigError =>
      'Não foi possível acessar as configurações. Verifique o endereço, o token e a versão 2.5 do servidor.';

  @override
  String get saveCustomTheme => 'Salvar como tema personalizado';

  @override
  String get serverAccessRefresh => 'Consultar acesso pelo terminal';

  @override
  String get removeImportedFont => 'Remover fonte importada';

  @override
  String get ttsSpeechSettings => 'Ajustes da fala';

  @override
  String get readingVoiceInherit => 'Usar configurações globais de voz';

  @override
  String get readingVoiceBackend => 'Motor de voz';

  @override
  String get readingVoiceHint =>
      'Voz, velocidade e tom deste documento neste aparelho. Ao alterar um ajuste, o documento passa a usar as próprias configurações.';

  @override
  String get ttsSpeechSettingsHint =>
      'Ao aplicar, o trecho atual recomeça com os novos ajustes. Se estiver pausado, continua pausado.';

  @override
  String get ttsNeuralPitchHint =>
      'Este motor mantém o tom da voz. A velocidade pode ser ajustada.';

  @override
  String get ttsSpeechTitle => 'Voz e ritmo';

  @override
  String get ttsTierSupertonic => 'Supertonic';

  @override
  String get ttsTierSupertonicHint =>
      'Vozes naturais · versão 2 exige menos processamento; versão 3 oferece mais idiomas';

  @override
  String get ttsSupertonicInt8PackHint =>
      'Modelo quantizado INT8 · M1, M2, F1 e F2';

  @override
  String get ttsSupertonicPackHint => 'Modelo FP32 original · M1 e M2';

  @override
  String get ttsModelLicense => 'Licença do modelo';

  @override
  String get ttsRecommended => 'Recomendada';

  @override
  String get remoteTitle => 'Voz fora do aparelho';

  @override
  String get remotePrivacy =>
      'O texto lido sai deste aparelho. No servidor Sépia ele fica com você; numa conta de nuvem pode gerar custo.';

  @override
  String get remoteWhere => 'Onde a voz é gerada';

  @override
  String get remoteSepiaPlain =>
      'Usa o servidor Sépia que você já sincroniza. Endereço e token vêm preenchidos quando existem.';

  @override
  String get remoteCloudPlain =>
      'A leitura é enviada para a conta abaixo. Confira o plano antes de ouvir um livro inteiro.';

  @override
  String get remoteInstallPortuguese => 'Instalar vozes em português';

  @override
  String get remoteInstallPortugueseHint =>
      'Baixa um modelo leve no servidor, cerca de 21 MB, e passa a usá-lo.';

  @override
  String get remoteAdvanced => 'Mais opções';

  @override
  String get remoteProvider => 'Provedor';

  @override
  String get remoteSepiaServer => 'Servidor Sépia';

  @override
  String get remoteRegion => 'Região do Azure';

  @override
  String get remoteServerUrl => 'Endereço do servidor TTS';

  @override
  String get remoteServerUrlHint =>
      'Vazio: usa o servidor da sincronização ou o endereço desta página.';

  @override
  String get remoteServerToken => 'Token do servidor (opcional)';

  @override
  String get remoteServerTokenHint =>
      'Vazio: usa o token da sincronização apenas ao herdar o endereço do servidor.';

  @override
  String get remoteApiKey => 'Chave da API';

  @override
  String get remoteVoiceId => 'Identificador da voz';

  @override
  String get remoteModel => 'Modelo';

  @override
  String get remoteConsent =>
      'Permitir enviar os trechos de leitura a este destino';

  @override
  String get remotePrefetch => 'Preparar a próxima fala';

  @override
  String get remotePrefetchHint =>
      'Pode consumir cota mesmo se você pausar ou pular o trecho. Desligado por padrão.';

  @override
  String get remoteLoadVoices => 'Conectar e listar vozes';

  @override
  String get remoteManualVoice => 'Digitar o identificador da voz';

  @override
  String get remoteRefreshVoices => 'Atualizar lista de vozes';

  @override
  String get remoteVoiceListHint =>
      'Conecte para carregar as vozes desse provedor.';

  @override
  String get serverVoiceModels => 'Vozes no servidor';

  @override
  String get serverVoiceModelsHint =>
      'Escolha uma voz. Se ela ainda não estiver no servidor, o Sépia baixa e ativa.';

  @override
  String get serverVoiceModelsError =>
      'Não foi possível abrir o catálogo. Confira o endereço, o token e a versão do servidor.';

  @override
  String get serverVoiceRuntime => 'Preparando as dependências no servidor…';

  @override
  String get serverVoiceDownloading => 'Baixando e verificando o modelo…';

  @override
  String get serverVoiceNeedsEspeak =>
      'Instale o eSpeak NG no servidor para usar este modelo.';

  @override
  String get serverVoiceInstallFailed =>
      'A instalação falhou. Tente novamente ou confira o log de instalação no servidor.';

  @override
  String get serverVoiceDisable => 'Desativar a voz no servidor';

  @override
  String get serverVoiceActive => 'Em uso';

  @override
  String get serverVoiceInstalled => 'Instalado';

  @override
  String get serverVoiceUse => 'Usar modelo';

  @override
  String get serverVoiceInstall => 'Baixar';

  @override
  String get serverVoiceRemove => 'Remover modelo';

  @override
  String get serverVoiceRemoveHint =>
      'Os arquivos do modelo serão removidos do servidor. Você poderá baixá-los novamente.';

  @override
  String get serverVoiceRetry => 'Tentar novamente';

  @override
  String get remoteSessionOnly =>
      'No navegador, esta configuração e a chave duram apenas nesta sessão.';

  @override
  String get remoteSecureStorage =>
      'Configuração e chave guardadas no armazenamento seguro do aparelho, fora da biblioteca e da sincronização.';

  @override
  String get remoteSetupGuide => 'Como configurar o servidor';

  @override
  String get remotePricing => 'Planos, cotas e condições do provedor';

  @override
  String get remoteForget => 'Apagar a configuração remota deste aparelho';

  @override
  String get remoteStorageError =>
      'Não foi possível acessar o armazenamento seguro. Verifique o chaveiro do sistema e tente novamente.';

  @override
  String get remoteConnectionError =>
      'Não foi possível conectar ou obter áudio válido. Confira região, endereço, voz e modelo.';

  @override
  String get remoteAuthenticationError =>
      'Verifique a chave ou token e as permissões da conta.';

  @override
  String get remoteQuotaError =>
      'Cota ou limite de solicitações atingido, ou servidor ocupado. Tente novamente mais tarde.';

  @override
  String get remoteServerUnavailable =>
      'TTS indisponível no servidor. O administrador precisa instalar o runtime/modelo e habilitar o recurso; consulte o guia.';

  @override
  String get remoteVoiceRequired => 'Informe ou selecione uma voz.';

  @override
  String get remoteShowKey => 'Mostrar chave';

  @override
  String get remoteHideKey => 'Ocultar chave';

  @override
  String get remoteEngine => 'Voz por API ou servidor';

  @override
  String get remoteEngineHint =>
      'Usa a conexão de rede e poupa o processamento de síntese no aparelho.';

  @override
  String get remoteConfigure => 'Configurar TTS remoto';

  @override
  String get remoteEnableServer => 'Habilitar TTS no servidor';

  @override
  String get remoteElevenLanguageHint =>
      'O Multilingual v2 detecta o idioma pelo texto. Outros modelos recebem este idioma quando compatível.';

  @override
  String get summaryAction => 'Resumo';

  @override
  String get summaryTitle => 'Resumo';

  @override
  String get summaryEmpty => 'Este documento ainda não tem resumo.';

  @override
  String get summaryGenerate => 'Gerar resumo';

  @override
  String get summaryRegenerate => 'Gerar de novo';

  @override
  String get summaryRegenerateConfirm =>
      'Gerar um novo resumo? O documento será enviado de novo para a IA e o resumo salvo será substituído.';

  @override
  String get summaryDelete => 'Apagar resumo';

  @override
  String get summaryDeleteConfirm => 'Apagar o resumo salvo deste documento?';

  @override
  String get summaryCopy => 'Copiar';

  @override
  String get summaryCopied => 'Resumo copiado';

  @override
  String get summaryGenerating => 'Gerando resumo…';

  @override
  String summaryGeneratingPart(int done, int total) {
    return 'Gerando resumo… parte $done de $total';
  }

  @override
  String get summaryCancel => 'Cancelar';

  @override
  String get summaryStale =>
      'O documento mudou depois que este resumo foi gerado.';

  @override
  String summaryMeta(String model, String locale, String date) {
    return '$model · $locale · $date';
  }

  @override
  String get summaryAiOff =>
      'A IA de resumo está desligada. Ligue nas configurações para gerar resumos.';

  @override
  String get summaryConfigureAi => 'Configurar IA';

  @override
  String get summaryDocumentChanged =>
      'O documento mudou durante a geração, então o resumo não foi salvo.';

  @override
  String get summaryErrorNotConfigured =>
      'Configure a IA e autorize o envio para gerar o resumo.';

  @override
  String get summaryErrorEmptyDocument =>
      'O documento está vazio, não há o que resumir.';

  @override
  String get summaryErrorAuthentication =>
      'A chave da API foi recusada. Confira a chave nas configurações da IA.';

  @override
  String get summaryErrorQuota =>
      'Cota ou limite de solicitações do Gemini atingido. Tente novamente mais tarde.';

  @override
  String get summaryErrorNetwork =>
      'Não foi possível falar com o Gemini. Confira a conexão e tente de novo.';

  @override
  String get summaryErrorProvider =>
      'O Gemini recusou a solicitação. Tente novamente ou confira o modelo configurado.';

  @override
  String get summaryErrorEmptyResult =>
      'O Gemini não devolveu um resumo. Nada foi salvo.';

  @override
  String get summaryErrorLocalStuck =>
      'A geração local travou. Feche e reabra o app para tentar de novo.';

  @override
  String get summaryQueued =>
      'Na fila, aguardando a geração anterior terminar.';

  @override
  String get summaryBatchAction => 'Resumir selecionados';

  @override
  String get summaryBatchTitle => 'Resumir vários documentos';

  @override
  String summaryBatchTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count documentos na seleção, pastas incluídas',
      one: '1 documento na seleção, pastas incluídas',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchNew(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sem resumo — geram',
      one: '1 sem resumo — gera',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchStaleToggle(int count) {
    return 'Regenerar os desatualizados ($count)';
  }

  @override
  String get summaryBatchStaleOn => 'Ligado: entram neste lote.';

  @override
  String get summaryBatchStaleOff => 'Desligado: ficam como estão.';

  @override
  String summaryBatchSkipUpToDate(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count já atualizados — pulam',
      one: '1 já atualizado — pula',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchSkipActive(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count já gerando — pulam',
      one: '1 já gerando — pula',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchSkipEmpty(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count vazios — pulam, sem gastar chamadas',
      one: '1 vazio — pula, sem gastar chamada',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchGeminiLine(int calls) {
    String _temp0 = intl.Intl.pluralLogic(
      calls,
      locale: localeName,
      other: '$calls chamadas',
      one: '1 chamada',
    );
    return 'Gemini: cerca de $_temp0 à API com a sua chave — uma por documento, mais nos muito longos. O custo depende do modelo escolhido nas configurações.';
  }

  @override
  String summaryBatchLocalLine(int parts) {
    String _temp0 = intl.Intl.pluralLogic(
      parts,
      locale: localeName,
      other: '$parts partes',
      one: '1 parte',
    );
    return 'Neste aparelho: cerca de $_temp0 no total, um documento por vez. Pode demorar e gastar bateria; nada sai do aparelho.';
  }

  @override
  String summaryBatchCap(int count, int max) {
    return 'Seriam $count para gerar, acima do máximo de $max por lote. Selecione menos documentos para continuar — nada foi cortado da lista.';
  }

  @override
  String summaryBatchGenerate(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Gerar $count resumos',
      one: 'Gerar 1 resumo',
    );
    return '$_temp0';
  }

  @override
  String get summaryBatchNothing => 'Nada para gerar nesta seleção.';

  @override
  String get summaryBatchTooLarge =>
      'Seleção grande demais para classificar aqui sem travar a tela. Selecione menos documentos para continuar — nada foi cortado da lista.';

  @override
  String get summaryBatchTooLargeNewOnly =>
      'Seleção grande demais para classificar tudo aqui sem travar a tela. Com os desatualizados desligados, os documentos novos geram e o resto fica como está — nada foi cortado da lista.';

  @override
  String get summaryBatchStaleToggleUnknown => 'Regenerar os desatualizados';

  @override
  String summaryBatchDetailMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '+$count documentos neste lote',
      one: '+1 documento neste lote',
    );
    return '$_temp0';
  }

  @override
  String get summaryBatchNoKey =>
      'O Gemini está escolhido, mas falta a chave da API.';

  @override
  String get summaryBatchNoConsent =>
      'Ainda falta autorizar o envio dos documentos ao Google (Gemini).';

  @override
  String get summaryBatchLocalMissing =>
      'O modelo local ainda não foi baixado neste aparelho.';

  @override
  String get summaryBatchAlreadyRunning =>
      'Já há um lote de resumos em andamento. Um por vez, para a fila ficar previsível.';

  @override
  String get summaryBatchOpenDetail => 'Ver o lote em andamento';

  @override
  String get summaryBatchDetailTitle => 'Resumos em lote';

  @override
  String summaryBatchProgress(int done, int total) {
    return '$done de $total prontos';
  }

  @override
  String get summaryBatchQueued => 'Na fila';

  @override
  String get summaryBatchRunning => 'Gerando…';

  @override
  String summaryBatchRunningPart(int done, int total) {
    return 'Gerando · parte $done de $total';
  }

  @override
  String get summaryBatchDone => 'Pronto';

  @override
  String get summaryBatchFailed => 'Falhou';

  @override
  String get summaryBatchCancelled => 'Cancelado';

  @override
  String get summaryBatchSkippedUpToDate => 'Pulado · já estava atualizado';

  @override
  String get summaryBatchSkippedStale =>
      'Pulado · desatualizado, ficou como está';

  @override
  String get summaryBatchSkippedActive => 'Pulado · já estava gerando';

  @override
  String get summaryBatchSkippedEmpty => 'Pulado · documento vazio';

  @override
  String get summaryBatchSkippedUnclassified =>
      'Pulado · seleção grande demais pra classificar';

  @override
  String get summaryBatchCancelBatch => 'Cancelar lote';

  @override
  String get summaryBatchCancelOne => 'Cancelar este resumo';

  @override
  String summaryBatchRetryFailed(int count) {
    return 'Tentar de novo os que falharam ($count)';
  }

  @override
  String get summaryBatchDismiss => 'Limpar';

  @override
  String get summaryBatchStopped =>
      'O lote parou aqui para a mesma falha não se repetir em todos os documentos restantes. Os que já ficaram prontos continuam prontos.';

  @override
  String summaryBatchCardTitle(int done, int total) {
    return 'Resumindo $done de $total';
  }

  @override
  String get summaryBatchCardDone => 'Resumos prontos';

  @override
  String get summaryBatchCardHint => 'Toque para ver o lote inteiro';

  @override
  String summaryBatchCardQueuedMore(int count) {
    return '+$count na fila · toque para ver tudo';
  }

  @override
  String get aiSection => 'IA de resumo';

  @override
  String get aiSectionDescription =>
      'Resume um documento e responde perguntas sobre ele em um chat salvo. Resumo e conversa sincronizam com o servidor; abrir as janelas de novo não envia nada.';

  @override
  String get aiMode => 'Modo';

  @override
  String get aiModeOff => 'Desligada';

  @override
  String get aiModeGemini => 'Gemini (nuvem)';

  @override
  String get aiGeminiKey => 'Chave da API do Gemini';

  @override
  String get aiGeminiModel => 'Modelo';

  @override
  String get aiGeminiModelHint =>
      'Padrão: o Flash-Lite estável mais recente quando esta versão saiu.';

  @override
  String get aiGeminiConsent =>
      'Autorizo enviar conteúdo ao Google (Gemini) para gerar resumos e responder no chat do documento';

  @override
  String get aiGeminiConsentHint =>
      'Ao gerar um resumo, o documento escolhido é enviado. No chat, cada pergunta envia o documento (ou o resumo salvo dele), os resumos de outros documentos que você anexou como contexto adicional, o histórico da conversa, o trecho referenciado, se houver, e a sua pergunta — inclusive quando a pergunta é refeita automaticamente depois de anexar contexto. Pergunta com trecho referenciado envia o trecho e o entorno — e, se a IA pedir e você aceitar, o documento completo; pergunta geral envia o documento completo (documento enorme demais vai em extratos). O documento completo e os resumos anexados podem ficar guardados no cache de contexto do Google por até uma hora para as perguntas seguintes reusarem sem reenviar. Nada é enviado só por abrir as janelas. A chave fica no armazenamento seguro deste aparelho, fora da sincronização.';

  @override
  String get aiGeminiConsentRenewal =>
      'Você autorizou uma versão anterior deste texto. O texto novo inclui o cache de contexto do Google (documento guardado por até uma hora no chat). Para o Gemini voltar a funcionar, leia o texto acima e autorize de novo.';

  @override
  String get aiSave => 'Salvar';

  @override
  String get aiForget => 'Apagar a configuração da IA deste aparelho';

  @override
  String get aiKeyRequired => 'Informe a chave da API para usar o Gemini.';

  @override
  String get aiConsentRequired =>
      'Autorize o envio ao Google para usar o Gemini.';

  @override
  String get aiSaved => 'Configuração da IA salva';

  @override
  String get aiModeLocal => 'Neste aparelho (local)';

  @override
  String get aiLocalModel => 'Modelo local';

  @override
  String get aiLocalHint =>
      'O documento não sai do aparelho. O modelo é baixado uma vez e pode ser apagado quando quiser. Modelos menores são mais rápidos, mas resumem pior.';

  @override
  String get aiLocalInstalled => 'Baixado neste aparelho';

  @override
  String get aiLocalNotInstalled => 'Ainda não baixado';

  @override
  String get aiLocalDownload => 'Baixar modelo';

  @override
  String get aiLocalDelete => 'Apagar modelo baixado';

  @override
  String aiLocalDeleteConfirm(String name, String size) {
    return 'Apagar o modelo baixado “$name” ($size)? O arquivo sai do aparelho e pode ser baixado de novo depois.';
  }

  @override
  String aiLocalDownloading(int percent) {
    return 'Baixando… $percent%';
  }

  @override
  String get aiLocalDownloadFailed =>
      'O download falhou. Tocar em baixar de novo continua de onde parou.';

  @override
  String get aiButton => 'IA';

  @override
  String get aiChatOpen => 'Perguntar à IA';

  @override
  String get aiChatTitle => 'Chat sobre o documento';

  @override
  String get aiChatEmpty =>
      'Pergunte qualquer coisa sobre este documento. A conversa fica salva aqui e sincroniza com o servidor.';

  @override
  String get aiChatHint => 'Sua pergunta…';

  @override
  String get aiChatSend => 'Enviar';

  @override
  String get aiChatExcerpt => 'Trecho referenciado';

  @override
  String get aiChatRemoveExcerpt => 'Remover trecho';

  @override
  String get aiChatAttachExcerpt => 'Referenciar um trecho';

  @override
  String get aiChatExcerptHint => 'Cole ou digite o trecho…';

  @override
  String get aiChatAskAboutSelection => 'Perguntar à IA';

  @override
  String get aiChatGenerating => 'A IA está respondendo…';

  @override
  String aiChatGeneratingPart(int done, int total) {
    return 'A IA está respondendo… parte $done de $total';
  }

  @override
  String aiChatGeneratingSummaries(int done, int total) {
    return 'Gerando resumos faltantes… $done de $total';
  }

  @override
  String get aiChatCancel => 'Cancelar';

  @override
  String get aiChatRetry => 'Tentar de novo';

  @override
  String get aiChatDelete => 'Apagar chat';

  @override
  String get aiChatDeleteConfirm =>
      'Apagar a conversa salva deste documento, incluindo o contexto anexado?';

  @override
  String get aiChatNeedsContext => 'Enviar contexto adicional';

  @override
  String get aiChatNeedsContextHint =>
      'A IA não achou a resposta no material atual. Você pode anexar o resumo de outros documentos para ela entender o contexto.';

  @override
  String get aiChatNeedsFullDocument => 'Enviar documento completo';

  @override
  String get aiChatNeedsFullDocumentHint =>
      'A IA não achou a resposta no material que recebeu. Você pode enviar o documento completo para ela responder de novo.';

  @override
  String get aiChatContextTitle => 'Contexto adicional';

  @override
  String get aiChatContextDescription =>
      'Escolha documentos para anexar. O que vai para a IA é o resumo de cada um, nunca o texto inteiro. Se algum ainda não tiver resumo, ele é gerado antes e fica salvo como resumo normal daquele documento.';

  @override
  String get aiChatContextHasSummary => 'Resumo salvo · será anexado';

  @override
  String get aiChatContextWillGenerate => 'Sem resumo · será gerado e anexado';

  @override
  String get aiChatContextAlready => 'Já anexado a este chat';

  @override
  String get aiChatContextAttach => 'Anexar resumos';

  @override
  String aiChatContextAttached(String titles) {
    return 'Resumos anexados: $titles';
  }

  @override
  String aiChatContextOverBudget(String titles) {
    return 'Não couberam no limite de contexto e ficaram de fora (nada foi cortado): $titles';
  }

  @override
  String aiChatContextNote(String titles) {
    return 'Contexto anexado (resumos): $titles';
  }

  @override
  String get aiChatAttachedList => 'Contexto anexado';

  @override
  String get aiChatAiOff =>
      'A IA está desligada. Ligue nas configurações para perguntar sobre o documento.';

  @override
  String get aiChatErrorEmptyDocument =>
      'O documento está vazio, não há sobre o que perguntar.';

  @override
  String get aiChatErrorGeneric =>
      'Não foi possível obter a resposta. Tente de novo.';

  @override
  String get aiChatCancelled => 'Geração cancelada.';

  @override
  String get aiChatDocumentChanged =>
      'O documento mudou enquanto a resposta era gerada, então a resposta não foi salva. Pergunte de novo para responder a partir da versão atual.';

  @override
  String aiChatContextUnavailable(String titles) {
    return 'Não foi possível anexar porque o documento foi excluído ou alterado durante a geração do resumo: $titles';
  }

  @override
  String aiChatContextDropped(String titles) {
    return 'Estes resumos anexados não couberam no contexto do provedor atual e ficaram fora desta resposta (continuam anexados ao chat): $titles';
  }

  @override
  String get serverUpdateChecking => 'Consultando o servidor…';

  @override
  String serverUpdateCurrent(String version) {
    return 'Servidor na versão $version, a mais recente.';
  }

  @override
  String serverUpdateAvailable(String version, String latest) {
    return 'Servidor na versão $version. A $latest está disponível.';
  }

  @override
  String get serverUpdateButton => 'Atualizar servidor';

  @override
  String serverUpdateOldServer(String version) {
    return 'Servidor na versão $version. Ele é anterior ao atualizador remoto: precisa de uma última atualização manual para passar a se atualizar pelo aplicativo.';
  }

  @override
  String get serverUpdateNeedsToken =>
      'Para atualizar remotamente, o servidor precisa do token de acesso configurado (SEPIA_TOKEN) e informado acima.';

  @override
  String get serverUpdateConfirmTitle => 'Atualizar o servidor?';

  @override
  String serverUpdateConfirmBody(String latest) {
    return 'O servidor vai baixar a versão $latest da release oficial, conferir o checksum, guardar backup da versão atual e reiniciar. A biblioteca não é tocada. Se a versão nova não subir, ele volta sozinho para a atual.';
  }

  @override
  String get serverUpdateWorking =>
      'Atualizando o servidor… ele baixa, confere e reinicia.';

  @override
  String get serverUpdateRestarting =>
      'Servidor reiniciando; conferindo se a versão nova responde…';

  @override
  String serverUpdateDone(String version) {
    return 'Servidor atualizado para a versão $version.';
  }

  @override
  String serverUpdateAuxiliaryWarning(String names) {
    return 'O bundle opcional de TTS do servidor ($names) não é compatível com esta versão do servidor, então as vozes do servidor ficam desligadas até esse bundle ser atualizado manualmente. A sincronização não é afetada.';
  }

  @override
  String get serverUpdateUnreachable =>
      'Não foi possível consultar o servidor para saber a versão dele.';

  @override
  String get serverUpdateUnauthorized =>
      'O servidor recusou: confira o token de acesso. Sem token configurado nele, a atualização remota fica bloqueada.';

  @override
  String serverUpdateRejected(String error) {
    return 'O servidor recusou a atualização: $error';
  }

  @override
  String get serverUpdateTimeout =>
      'A versão nova não respondeu a tempo. O servidor pode ter voltado sozinho para a versão anterior; confira a versão acima em alguns instantes.';

  @override
  String serverUpdateLatestFailed(String version) {
    return 'Servidor na versão $version. Não foi possível consultar a versão mais recente.';
  }
}
