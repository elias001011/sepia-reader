import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/document_ai_chat.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/screens/ai_settings_sheet.dart';
import 'package:sepia_reader/screens/document_ai_chat_sheet.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/local_model_catalog.dart';
import 'package:sepia_reader/services/ai/local_model_download_manager.dart';
import 'package:sepia_reader/services/ai/local_summary_engine_io.dart';
import 'package:sepia_reader/services/ai/local_summary_types.dart';
import 'package:sepia_reader/services/ai/summary_generation_manager.dart';
import 'package:sepia_reader/services/tts/voice_catalog.dart';
import 'package:sepia_reader/services/tts/voice_download_manager.dart';
import 'package:sepia_reader/services/tts/voice_store.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/widgets/sheet_scaffold.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

const geminiConfig = AiSummaryConfig(
  mode: AiSummaryMode.gemini,
  geminiApiKey: 'chave-de-teste',
  geminiConsentVersion: currentGeminiConsentVersion,
);

http.Response geminiAnswer(String text) => http.Response(
  jsonEncode({
    'candidates': [
      {
        'finishReason': 'STOP',
        'content': {
          'parts': [
            {'text': text},
          ],
        },
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

String promptOf(http.Request request) {
  final body = jsonDecode(request.body) as Map<String, dynamic>;
  final contents = body['contents'] as List;
  final parts = (contents.first as Map)['parts'] as List;
  return (parts.first as Map)['text'] as String;
}

GeminiSummaryClient fakeGemini(String Function(String prompt) answer) =>
    GeminiSummaryClient(
      client: MockClient(
        (request) async => geminiAnswer(answer(promptOf(request))),
      ),
    );

/// Gemini whose reply waits for [release], so a test can edit/delete
/// things while generation is genuinely in flight.
GeminiSummaryClient blockingGemini(
  Completer<void> started,
  Completer<void> release,
  String Function(String prompt) answer,
) => GeminiSummaryClient(
  client: MockClient((request) async {
    final prompt = promptOf(request);
    if (!started.isCompleted) started.complete();
    await release.future;
    return geminiAnswer(answer(prompt));
  }),
);

Future<void> waitChatIdle(AppController controller, String documentId) async {
  for (var i = 0; i < 200; i++) {
    if (!controller.aiChatGeneration.isRunning(documentId)) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('chat generation never finished');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('attach revalida no plano final', () {
    test(
      'documento editado durante a geração de outro não anexa resumo velho',
      () async {
        final controller = AppController(updateChecker: offlineUpdateChecker());
        await controller.initialize();
        final main = await controller.createDocument(
          title: 'Livro 2',
          content: 'Ela voltou anos depois.',
        );
        final edited = await controller.createDocument(
          title: 'Livro 1',
          content: 'Ana nasceu em Lisboa.',
        );
        final missing = await controller.createDocument(
          title: 'Livro 0',
          content: 'Antes de tudo, o mar.',
        );
        await controller.saveDocumentSummary(
          document: edited,
          text: 'Resumo da versão de Lisboa.',
          locale: 'pt-BR',
          provider: 'gemini',
          model: 'modelo',
        );
        final started = Completer<void>();
        final release = Completer<void>();
        final attaching = controller.attachAiChatContext(
          document: main,
          config: geminiConfig,
          localeTag: 'pt-BR',
          chosen: [edited, missing],
          client: blockingGemini(
            started,
            release,
            (prompt) => prompt.contains('Summarize')
                ? 'Resumo do livro 0.'
                : 'Ela é a Ana.',
          ),
        );
        await started.future;
        // Edited while the other summary generates: its saved summary
        // is now stale and must not be attached.
        await controller.updateDocument(
          edited.copyWith(content: 'Ana nasceu no Porto.'),
        );
        release.complete();
        final plan = await attaching;
        expect(plan?.unavailableTitles, ['Livro 1']);
        expect(plan?.overBudgetTitles, isEmpty);
        expect(plan?.attachments.map((a) => a.title), ['Livro 0']);
        final chat = controller.aiChatForDocument(main.id)!;
        expect(chat.contextAttachments.map((a) => a.title), ['Livro 0']);
        // The outcome survives closing the window: it lives in the
        // controller, not only in the returned plan.
        expect(controller.aiChatAttachPlan(main.id)?.unavailableTitles, [
          'Livro 1',
        ]);
        controller.dispose();
      },
    );

    test('resposta de versão velha é descartada com aviso', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final document = await controller.createDocument(
        title: 'Livro',
        content: 'Ana voltou.',
      );
      final started = Completer<void>();
      final release = Completer<void>();
      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem voltou?',
        client: blockingGemini(started, release, (_) => 'A Ana.'),
      );
      await started.future;
      await controller.updateDocument(
        document.copyWith(content: 'Bia voltou.'),
      );
      release.complete();
      await waitChatIdle(controller, document.id);
      final chat = controller.aiChatForDocument(document.id)!;
      expect(
        chat.messages.where((m) => m.role == AiChatRole.assistant),
        isEmpty,
      );
      final job = controller.aiChatGeneration.jobFor(document.id);
      expect(job?.state, SummaryGenerationState.failed);
      expect(job?.documentChanged, isTrue);
      controller.dispose();
    });
  });

  group('cancelamento libera o job', () {
    test('cancelar o Gemini aborta o POST e libera na hora', () async {
      final capture = _CapturingClient();
      final client = GeminiSummaryClient(client: capture);
      final token = SummaryCancelToken();
      final generating = client.generateText(
        geminiConfig,
        'prompt',
        cancelToken: token,
      );
      await capture.started.future;
      expect(capture.request, isA<http.AbortableRequest>());
      token.cancel();
      await expectLater(
        generating.timeout(const Duration(seconds: 2)),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.cancelled,
          ),
        ),
      );
      // The abort trigger fired, so a real client tears the request
      // down instead of waiting for Google.
      await (capture.request as http.AbortableRequest).abortTrigger!.timeout(
        const Duration(seconds: 2),
      );
      capture.release.complete();
    });

    test(
      'cancelar durante o load local libera o chamador, não a fila',
      () async {
        final queue = LocalModelGenerationQueue();
        final gate = Completer<void>();
        final token = SummaryCancelToken();
        final order = <String>[];
        final first = queue.run(() async {
          order.add('first-start');
          await gate.future; // the model load, which polls nothing
          order.add('first-end');
          return 1;
        }, cancelToken: token);
        final second = queue.run(() async {
          order.add('second');
          return 2;
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));
        token.cancel();
        await expectLater(
          first.timeout(const Duration(seconds: 2)),
          throwsA(
            isA<SummaryException>().having(
              (e) => e.failure,
              'failure',
              SummaryFailure.cancelled,
            ),
          ),
        );
        // The queue slot is still held: no second model loads while the
        // cancelled one is still unwinding.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(order, ['first-start']);
        gate.complete();
        expect(await second, 2);
        expect(order, ['first-start', 'first-end', 'second']);
      },
    );

    test(
      'discard some com o job e não mata um job novo do mesmo documento',
      () async {
        final manager = SummaryGenerationManager();
        final firstGate = Completer<bool>();
        manager.start('doc-1', (_, _, _) => firstGate.future);
        manager.discard('doc-1');
        expect(manager.jobFor('doc-1'), isNull);
        final secondGate = Completer<bool>();
        manager.start('doc-1', (_, _, _) => secondGate.future);
        expect(manager.isRunning('doc-1'), isTrue);
        firstGate.complete(true);
        await Future<void>.delayed(Duration.zero);
        // The orphaned first run settling must not remove the new job.
        expect(manager.isRunning('doc-1'), isTrue);
        secondGate.complete(true);
        await Future<void>.delayed(Duration.zero);
        expect(manager.jobFor('doc-1'), isNull);
        manager.dispose();
      },
    );
  });

  test('pergunta e trecho salvos têm teto com marcador', () async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final document = await controller.createDocument(
      title: 'Livro',
      content: 'Texto.',
    );
    await controller.startAiChatQuestion(
      document: document,
      config: geminiConfig,
      localeTag: 'pt-BR',
      question: 'p' * 9000,
      excerpt: 't' * 5000,
      client: fakeGemini((_) => 'Resposta.'),
    );
    await waitChatIdle(controller, document.id);
    final saved = controller.aiChatForDocument(document.id)!.messages.first;
    expect(saved.text.length, aiChatMaxQuestionChars);
    expect(saved.text, contains('cut to fit'));
    expect(saved.excerpt!.length, aiChatMaxExcerptChars);
    expect(saved.excerpt, contains('cut to fit'));
    // And one arriving over sync unbounded is capped on the way in.
    final restored = AiChatMessage.fromJson({
      'id': 'm1',
      'role': 'user',
      'text': 'p' * 9000,
      'excerpt': 't' * 5000,
      'createdAt': DateTime.utc(2026, 12, 12).toIso8601String(),
    });
    expect(restored.text.length, aiChatMaxQuestionChars);
    expect(restored.excerpt!.length, aiChatMaxExcerptChars);
    controller.dispose();
  });

  test('settings numéricos são clampados no fromJson', () {
    final restored = AppSettings.fromJson(const {
      'readerFontSize': 10000,
      'readerLineHeight': -3,
      'readerWidth': 10,
      'ttsRate': 99,
      'ttsPitch': 0,
      'uiScale': 42,
    });
    expect(restored.readerFontSize, 34);
    expect(restored.readerLineHeight, 1.2);
    expect(restored.readerWidth, 520);
    expect(restored.ttsRate, 2.0);
    expect(restored.ttsPitch, 0.5);
    expect(restored.uiScale, 1.6);
    final nan = AppSettings.fromJson({'readerFontSize': double.nan});
    expect(nan.readerFontSize, 20);
  });

  test('isInstalled confere magic GGUF e faixa de tamanho', () async {
    final dir = await Directory.systemTemp.createTemp('sepia-model-');
    addTearDown(() => dir.delete(recursive: true));
    const model = LocalSummaryModel(
      id: 'teste',
      label: 'Teste',
      repo: 'repo',
      file: 'teste.gguf',
      approxBytes: 100,
      license: 'MIT',
      chunkChars: 1000,
    );
    final engine = createLocalSummaryEngineForTest(
      clientFactory: () => MockClient((_) async => http.Response('', 500)),
      supportDirectoryPath: () async => dir.path,
    );
    final file = File('${dir.path}/ai-models/teste.gguf');
    await file.parent.create(recursive: true);

    expect(await engine.isInstalled(model), isFalse);
    await file.writeAsBytes([...'GGUF'.codeUnits, ...List.filled(96, 0)]);
    expect(await engine.isInstalled(model), isTrue);
    // Right size, not a GGUF (an error page that landed at the path).
    await file.writeAsBytes(List.filled(100, 0x3c));
    expect(await engine.isInstalled(model), isFalse);
    // A GGUF, but far outside the plausible size band.
    await file.writeAsBytes([...'GGUF'.codeUnits, ...List.filled(196, 0)]);
    expect(await engine.isInstalled(model), isFalse);
    await file.writeAsBytes([...'GGUF'.codeUnits, ...List.filled(46, 0)]);
    expect(await engine.isInstalled(model), isFalse);
  });

  group('managers de download', () {
    test('voz: remove não apaga com job em andamento; cancelar falhado '
        'dispensa', () async {
      final store = _FakeVoiceStore();
      final manager = VoiceDownloadManager(store: store);
      await manager.refreshInstalled();
      final pack = voicePacks.first;
      manager.enqueue(pack);
      await Future<void>.delayed(Duration.zero);
      await manager.remove(pack);
      expect(store.removed, isEmpty);
      expect(manager.jobFor(pack), isNotNull);
      store.fail(pack.id, StateError('sem rede'));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor(pack)?.state, VoiceDownloadState.failed);
      manager.cancel(pack);
      expect(manager.jobFor(pack), isNull);
      manager.dispose();
    });

    test('modelo local: remove não apaga com job em andamento', () async {
      final engine = _FakeLocalEngine();
      final manager = LocalModelDownloadManager(engine: engine);
      final model = localSummaryModels.first;
      manager.enqueue(model);
      await Future<void>.delayed(Duration.zero);
      await manager.remove(model);
      expect(engine.deleted, isEmpty);
      expect(manager.jobFor(model), isNotNull);
      engine.failDownload();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor(model)?.state, LocalModelDownloadState.failed);
      await manager.remove(model);
      expect(engine.deleted, [model.id]);
      expect(manager.jobFor(model), isNull);
      manager.dispose();
    });
  });

  testWidgets('revogar o consentimento mantendo o modo Gemini salva', (
    tester,
  ) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.aiSummaryConfig.save(geminiConfig);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                enableDrag: false,
                builder: (_) => AiSettingsSheet(
                  store: controller.aiSummaryConfig,
                  downloads: controller.localModelDownloads,
                ),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    final consentSwitch = find.byType(Switch);
    expect(consentSwitch, findsOneWidget);
    expect(tester.widget<Switch>(consentSwitch).value, isTrue);
    await tester.ensureVisible(consentSwitch);
    await tester.tap(consentSwitch);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    final saved = await controller.aiSummaryConfig.load();
    expect(saved.mode, AiSummaryMode.gemini);
    expect(saved.geminiConsentVersion, 0);
    expect(saved.geminiReady, isFalse);
    expect(saved.geminiApiKey, 'chave-de-teste');
    controller.dispose();
  });

  testWidgets('chat abre no fim, virtualizado, e segue o envio', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.aiSummaryConfig.save(geminiConfig);
    final document = await controller.createDocument(
      title: 'Livro',
      content: 'Texto do livro.',
    );
    var asks = 0;
    final client = fakeGemini((_) => 'Resposta número ${++asks}.');
    // Real async for seeding: inside testWidgets' fake-async zone a
    // Future.delayed poll would never fire.
    await tester.runAsync(() async {
      for (var i = 1; i <= 30; i++) {
        await controller.startAiChatQuestion(
          document: document,
          config: geminiConfig,
          localeTag: 'pt-BR',
          question: 'Pergunta número $i?',
          client: client,
        );
        await waitChatIdle(controller, document.id);
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: DocumentAiChatSheet(
            controller: controller,
            documentId: document.id,
            client: client,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Opens at the newest message; the oldest is not even built.
    expect(find.textContaining('Resposta número 30'), findsOneWidget);
    expect(find.textContaining('Pergunta número 1?'), findsNothing);
    // Sending follows to the end.
    await tester.enterText(find.byType(TextField), 'Pergunta nova?');
    await tester.tap(find.text('Enviar'));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (!controller.aiChatGeneration.isRunning(document.id)) break;
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('Pergunta nova?'), findsOneWidget);
    expect(find.textContaining('Resposta número 31'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('seleção fantasma é podada no refresh da biblioteca', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'sepia.settings.v1': jsonEncode(
        const AppSettings(localeCode: 'en').toJson(),
      ),
    });
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final first = await controller.createDocument(title: 'First');
    await controller.createDocument(title: 'Second');
    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('First.md'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Move selected items…'), findsOneWidget);
    // Deleted elsewhere (a sync landing): the selection must not
    // linger as a ghost count in the bar.
    await controller.deleteDocument(first.id);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Move selected items…'), findsNothing);
    // SepiaApp owns and disposes the controller.
  });
}

/// An HTTP client that captures the request and blocks until released,
/// like a provider that never answers.
class _CapturingClient extends http.BaseClient {
  http.BaseRequest? request;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    if (!started.isCompleted) started.complete();
    await release.future;
    return http.StreamedResponse(const Stream.empty(), 200);
  }
}

class _FakeVoiceStore implements VoiceStorage {
  final removed = <String>[];
  final Map<String, Completer<void>> _pending = {};

  @override
  bool get isSupported => true;

  @override
  Future<bool> isInstalled(VoicePack pack) async => false;

  @override
  Future<List<VoicePack>> installedPacks() async => const [];

  @override
  Future<void> remove(VoicePack pack) async => removed.add(pack.id);

  @override
  Future<void> install(
    VoicePack pack, {
    void Function(VoiceInstallProgress)? onProgress,
    bool Function()? shouldCancel,
  }) {
    final completer = Completer<void>();
    _pending[pack.id] = completer;
    return completer.future;
  }

  void fail(String packId, Object error) =>
      _pending.remove(packId)?.completeError(error);
}

class _FakeLocalEngine implements LocalSummaryEngine {
  final deleted = <String>[];
  Completer<void>? _download;

  @override
  bool get supported => true;

  @override
  Future<bool> isInstalled(LocalSummaryModel model) async => false;

  @override
  Future<void> download(
    LocalSummaryModel model, {
    void Function(int received, int total)? onProgress,
    SummaryCancelToken? cancelToken,
  }) {
    _download = Completer<void>();
    return _download!.future;
  }

  void failDownload() =>
      _download?.completeError(const SummaryException(SummaryFailure.network));

  @override
  Future<void> delete(LocalSummaryModel model) async => deleted.add(model.id);

  @override
  Future<List<String>> generateTexts({
    required LocalSummaryModel model,
    required List<String> prompts,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => const [];

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => '';
}
