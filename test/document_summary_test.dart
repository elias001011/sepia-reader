import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/models/document_summary.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/models/syncable.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/local_model_catalog.dart';
import 'package:sepia_reader/services/ai/local_model_download_manager.dart';
import 'package:sepia_reader/services/ai/local_summary_types.dart';
import 'package:sepia_reader/services/ai/summary_generation_manager.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

LibraryDocument document({String title = 'Livro', String content = 'Texto.'}) {
  final now = DateTime.utc(2026, 12, 11);
  return LibraryDocument(
    id: 'doc-1',
    title: title,
    content: content,
    extension: 'md',
    createdAt: now,
    updatedAt: now,
  );
}

const readyConfig = AiSummaryConfig(
  mode: AiSummaryMode.gemini,
  geminiApiKey: 'test-key',
  geminiConsentVersion: currentGeminiConsentVersion,
);

String geminiBody(String text) => jsonEncode({
  'candidates': [
    {
      'content': {
        'parts': [
          {'text': text},
        ],
      },
    },
  ],
});

void main() {
  _downloadManagerTests();
  _generationManagerTests();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  group('DocumentSummary', () {
    test('tombstone não carrega o texto do resumo', () {
      final now = DateTime.utc(2026, 12, 11);
      final summary = DocumentSummary(
        documentId: 'doc-1',
        text: 'segredo resumido',
        locale: 'pt-BR',
        provider: 'gemini',
        model: defaultGeminiSummaryModel,
        sourceHash: 'hash',
        createdAt: now,
        updatedAt: now,
        deletedAt: now,
      );
      expect(summary.toJson()['text'], '');
      expect(summary.id, 'doc-1');
    });

    test('hash denuncia edição e renomeação', () {
      final original = document();
      final hash = documentSummarySourceHash(original);
      expect(documentSummarySourceHash(document()), hash);
      expect(
        documentSummarySourceHash(document(content: 'Outro texto.')),
        isNot(hash),
      );
      expect(
        documentSummarySourceHash(document(title: 'Outro título')),
        isNot(hash),
      );
    });

    test('round-trip JSON preserva os campos', () {
      final now = DateTime.utc(2026, 12, 11, 12);
      final summary = DocumentSummary(
        documentId: 'doc-1',
        text: 'Resumo.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: 'gemini-3.5-flash-lite',
        sourceHash: 'abc',
        createdAt: now,
        updatedAt: now,
      );
      final restored = DocumentSummary.fromJson(summary.toJson());
      expect(restored.text, 'Resumo.');
      expect(restored.locale, 'pt-BR');
      expect(restored.model, 'gemini-3.5-flash-lite');
      expect(restored.isDeleted, isFalse);
    });
  });

  group('AiSummaryConfig', () {
    test('nasce desligada e sem consentimento', () {
      const config = AiSummaryConfig();
      expect(config.mode, AiSummaryMode.off);
      expect(config.geminiReady, isFalse);
      expect(config.geminiModel, defaultGeminiSummaryModel);
    });

    test('Gemini só fica pronto com chave e consentimento', () {
      expect(readyConfig.geminiReady, isTrue);
      expect(readyConfig.copyWith(geminiConsent: false).geminiReady, isFalse);
      expect(readyConfig.copyWith(geminiApiKey: ' ').geminiReady, isFalse);
      expect(
        readyConfig.copyWith(mode: AiSummaryMode.off).geminiReady,
        isFalse,
      );
    });

    test('consentimento antigo (só resumo) não vale pro escopo novo', () {
      // Config saved before consent was versioned: the bool alone.
      final migrated = AiSummaryConfig.fromJson({
        'mode': 'gemini',
        'geminiApiKey': 'test-key',
        'geminiModel': defaultGeminiSummaryModel,
        'geminiConsent': true,
        'localModelId': defaultLocalSummaryModelId,
      });
      // Honest migration: mode and key survive, Gemini does not.
      expect(migrated.mode, AiSummaryMode.gemini);
      expect(migrated.geminiApiKey, 'test-key');
      expect(migrated.geminiConsentVersion, 1);
      expect(migrated.geminiConsent, isFalse);
      expect(migrated.geminiConsentNeedsRenewal, isTrue);
      expect(migrated.geminiReady, isFalse);
      // Re-saving the migrated config must not resurrect the old bool.
      final resaved = migrated.toJson();
      expect(resaved['geminiConsent'], isFalse);
      expect(AiSummaryConfig.fromJson(resaved).geminiReady, isFalse);
      // Accepting the current text is what makes it ready again, and
      // that survives the round-trip.
      final renewed = migrated.copyWith(geminiConsent: true);
      expect(renewed.geminiConsentVersion, currentGeminiConsentVersion);
      expect(renewed.geminiConsentNeedsRenewal, isFalse);
      expect(renewed.geminiReady, isTrue);
      expect(AiSummaryConfig.fromJson(renewed.toJson()).geminiReady, isTrue);
      // Revoking clears the record instead of leaving a stale version.
      expect(renewed.copyWith(geminiConsent: false).geminiConsentVersion, 0);
    });

    test('com consentimento antigo nenhuma requisição sai', () async {
      var calls = 0;
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          calls++;
          return http.Response(geminiBody('x'), 200);
        }),
      );
      final oldConsent = AiSummaryConfig.fromJson({
        'mode': 'gemini',
        'geminiApiKey': 'test-key',
        'geminiConsent': true,
      });
      await expectLater(
        client.summarize(document(), config: oldConsent, localeTag: 'pt-BR'),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.notConfigured,
          ),
        ),
      );
      await expectLater(
        client.generateText(oldConsent, 'Quem é ela?'),
        throwsA(isA<SummaryException>()),
      );
      expect(calls, 0);
    });
  });

  group('splitSummaryChunks', () {
    test('documento curto é um trecho só', () {
      expect(splitSummaryChunks('abc'), ['abc']);
    });

    test('corta em fronteira de parágrafo sem perder texto', () {
      final paragraph = 'a' * 60;
      final content = List.filled(10, paragraph).join('\n\n');
      final chunks = splitSummaryChunks(content, maxChars: 150);
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(150));
      }
      expect(chunks.join('\n\n'), content);
    });
  });

  group('GeminiSummaryClient', () {
    test(
      'pede o resumo no idioma do sistema e manda a chave no header',
      () async {
        late http.Request captured;
        final client = GeminiSummaryClient(
          client: MockClient((request) async {
            captured = request;
            return http.Response(geminiBody('Um resumo.'), 200);
          }),
        );
        final text = await client.summarize(
          document(content: 'An English document.'),
          config: readyConfig,
          localeTag: 'pt-BR',
        );
        expect(text, 'Um resumo.');
        expect(captured.headers['x-goog-api-key'], 'test-key');
        expect(captured.url.toString(), isNot(contains('test-key')));
        expect(
          captured.url.path,
          '/v1beta/models/gemini-3.5-flash-lite:generateContent',
        );
        final body = jsonDecode(captured.body) as Map<String, dynamic>;
        final prompt =
            (((body['contents'] as List).first as Map)['parts'] as List).first
                as Map;
        expect(prompt['text'], contains('"pt-BR"'));
        expect(prompt['text'], contains('An English document.'));
      },
    );

    test('sem consentimento nenhuma requisição sai', () async {
      var calls = 0;
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          calls++;
          return http.Response(geminiBody('x'), 200);
        }),
      );
      await expectLater(
        client.summarize(
          document(),
          config: readyConfig.copyWith(geminiConsent: false),
          localeTag: 'pt-BR',
        ),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.notConfigured,
          ),
        ),
      );
      expect(calls, 0);
    });

    test('documento vazio não chama a IA', () async {
      final client = GeminiSummaryClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      await expectLater(
        client.summarize(
          document(content: '   '),
          config: readyConfig,
          localeTag: 'pt-BR',
        ),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.emptyDocument,
          ),
        ),
      );
    });

    test('erros do provedor viram falhas explicáveis', () async {
      for (final (status, failure) in [
        (401, SummaryFailure.authentication),
        (403, SummaryFailure.authentication),
        (429, SummaryFailure.quota),
        (500, SummaryFailure.provider),
      ]) {
        final client = GeminiSummaryClient(
          client: MockClient(
            (_) async => http.Response('{"error":"nope"}', status),
          ),
        );
        await expectLater(
          client.summarize(document(), config: readyConfig, localeTag: 'en'),
          throwsA(
            isA<SummaryException>().having(
              (e) => e.failure,
              'failure',
              failure,
            ),
          ),
        );
      }
    });

    test('resposta sem texto não vira resumo vazio salvo', () async {
      final client = GeminiSummaryClient(
        client: MockClient(
          (_) async => http.Response('{"candidates":[]}', 200),
        ),
      );
      await expectLater(
        client.summarize(document(), config: readyConfig, localeTag: 'en'),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.emptyResult,
          ),
        ),
      );
    });

    test('documento longo resume em partes e combina', () async {
      final prompts = <String>[];
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final prompt =
              (((body['contents'] as List).first as Map)['parts'] as List).first
                  as Map;
          prompts.add(prompt['text'] as String);
          return http.Response(geminiBody('parte ${prompts.length}'), 200);
        }),
      );
      // Just over one chunk: two partials plus the combining request.
      final content = List.filled(20000, 'palavra').join(' ');
      final text = await client.summarize(
        document(content: content),
        config: readyConfig,
        localeTag: 'pt-BR',
      );
      expect(prompts.length, greaterThan(2));
      expect(prompts.last, contains('Combine the partial summaries'));
      expect(text, 'parte ${prompts.length}');
    });
  });

  group('AppController summaries', () {
    Future<AppController> controllerWithDocument() async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      await controller.createDocument(title: 'Livro', content: 'Texto.');
      return controller;
    }

    test('resumo salvo reabre do estado, sem gerar de novo', () async {
      final controller = await controllerWithDocument();
      final doc = controller.documents.firstWhere((d) => d.title == 'Livro');
      final saved = await controller.saveDocumentSummary(
        document: doc,
        text: 'Resumo salvo.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: defaultGeminiSummaryModel,
      );
      expect(saved, isTrue);
      final summary = controller.summaryForDocument(doc.id);
      expect(summary?.text, 'Resumo salvo.');
      expect(summary!.isStaleFor(doc), isFalse);
    });

    test('documento editado durante a geração não recebe o resumo', () async {
      final controller = await controllerWithDocument();
      final doc = controller.documents.firstWhere((d) => d.title == 'Livro');
      await controller.updateDocument(doc.copyWith(content: 'Texto novo.'));
      final saved = await controller.saveDocumentSummary(
        document: doc,
        text: 'Resumo da versão velha.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: defaultGeminiSummaryModel,
      );
      expect(saved, isFalse);
      expect(controller.summaryForDocument(doc.id), isNull);
    });

    test('excluir o documento apaga o resumo junto', () async {
      final controller = await controllerWithDocument();
      final doc = controller.documents.firstWhere((d) => d.title == 'Livro');
      await controller.saveDocumentSummary(
        document: doc,
        text: 'Resumo.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: defaultGeminiSummaryModel,
      );
      await controller.deleteDocument(doc.id);
      expect(controller.summaryForDocument(doc.id), isNull);
    });

    test('apagar o resumo não mexe no documento', () async {
      final controller = await controllerWithDocument();
      final doc = controller.documents.firstWhere((d) => d.title == 'Livro');
      await controller.saveDocumentSummary(
        document: doc,
        text: 'Resumo.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: defaultGeminiSummaryModel,
      );
      await controller.deleteDocumentSummary(doc.id);
      expect(controller.summaryForDocument(doc.id), isNull);
      expect(controller.documentById(doc.id), isNotNull);
    });
  });

  group('IA local', () {
    test('catálogo tem o Liquid 1.7B como padrão e opções leves', () {
      expect(localSummaryModels.first.id, defaultLocalSummaryModelId);
      expect(localSummaryModels.length, 3);
      final sizes = localSummaryModels.map((m) => m.approxBytes).toList();
      expect(sizes, orderedEquals([...sizes]..sort((a, b) => b - a)));
      for (final model in localSummaryModels) {
        expect(model.downloadUri.host, 'huggingface.co');
        expect(model.downloadUri.path, endsWith(model.file));
      }
      expect(
        localSummaryModelById('desconhecido').id,
        defaultLocalSummaryModelId,
      );
    });

    test('modo local e modelo sobrevivem ao JSON da configuração', () {
      const config = AiSummaryConfig(
        mode: AiSummaryMode.local,
        localModelId: 'qwen3.5-0.8b-q4km',
      );
      final restored = AiSummaryConfig.fromJson(config.toJson());
      expect(restored.mode, AiSummaryMode.local);
      expect(restored.localModelId, 'qwen3.5-0.8b-q4km');
      expect(restored.geminiReady, isFalse);
    });

    test('documento longo combina em rodadas sem prompt gigante', () async {
      final doc = LibraryDocument(
        id: 'doc',
        title: 'Longo',
        content: List.filled(
          60,
          'Parágrafo de teste com algum texto.',
        ).join('\n\n'),
        extension: 'md',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      var calls = 0;
      var largestPrompt = 0;
      final text = await summarizeInParts(
        doc,
        localeTag: 'pt-BR',
        chunkChars: 400,
        generate: (prompt) async {
          calls++;
          if (prompt.length > largestPrompt) largestPrompt = prompt.length;
          // Each partial stays sizeable, forcing more than one combine
          // round instead of a single oversized final prompt.
          return 'Resumo parcial ${'x' * 200}';
        },
      );
      expect(text, startsWith('Resumo parcial'));
      expect(calls, greaterThan(4));
      expect(largestPrompt, lessThan(1600));
    });
  });
}

class _FakeLocalEngine implements LocalSummaryEngine {
  final installed = <String>{};
  final gate = Completer<void>();
  bool blockDownloads = false;

  @override
  bool get supported => true;

  @override
  Future<bool> isInstalled(LocalSummaryModel model) async =>
      installed.contains(model.id);

  @override
  Future<void> download(
    LocalSummaryModel model, {
    SummaryCancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    onProgress?.call(50, 100);
    if (blockDownloads) await gate.future;
    cancelToken?.throwIfCancelled();
    installed.add(model.id);
  }

  @override
  Future<void> delete(LocalSummaryModel model) async =>
      installed.remove(model.id);

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => 'ok';

  @override
  Future<List<String>> generateTexts({
    required LocalSummaryModel model,
    required List<String> prompts,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => [for (final _ in prompts) 'ok'];
}

void _downloadManagerTests() {
  group('download do modelo local em segundo plano', () {
    test('job sobrevive sem a janela e conclui instalado', () async {
      final engine = _FakeLocalEngine()..blockDownloads = true;
      final manager = LocalModelDownloadManager(engine: engine);
      final model = localSummaryModels.first;
      await manager.refreshInstalled();
      manager.enqueue(model);
      manager.enqueue(model); // segunda vez é no-op
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor(model)?.state, LocalModelDownloadState.running);
      expect(manager.jobFor(model)?.fraction, 0.5);
      engine.gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor(model), isNull);
      expect(manager.isInstalled(model), isTrue);
      manager.dispose();
    });

    test('cancelar remove o job sem instalar', () async {
      final engine = _FakeLocalEngine()..blockDownloads = true;
      final manager = LocalModelDownloadManager(engine: engine);
      final model = localSummaryModels.first;
      manager.enqueue(model);
      await Future<void>.delayed(Duration.zero);
      manager.cancel(model);
      engine.gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor(model), isNull);
      expect(manager.isInstalled(model), isFalse);
      manager.dispose();
    });
  });
}

void _generationManagerTests() {
  group('geração de resumo em segundo plano', () {
    test('job roda sem a janela, reporta progresso e some ao salvar', () async {
      final manager = SummaryGenerationManager();
      final gate = Completer<bool>();
      manager.start('doc-1', (token, onProgress, _) {
        onProgress(1, 3);
        return gate.future;
      });
      manager.start('doc-1', (token, onProgress, _) async => true);
      expect(manager.isRunning('doc-1'), isTrue);
      expect(manager.jobFor('doc-1')?.progressDone, 1);
      gate.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor('doc-1'), isNull);
      manager.dispose();
    });

    test('só o cancelar para: job cancelado fica pra oferecer retry', () async {
      final manager = SummaryGenerationManager();
      final gate = Completer<void>();
      manager.start('doc-1', (token, onProgress, _) async {
        await gate.future;
        token.throwIfCancelled();
        return true;
      });
      manager.cancel('doc-1');
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(manager.jobFor('doc-1')?.state, SummaryGenerationState.cancelled);
      expect(manager.isRunning('doc-1'), isFalse);
      manager.dispose();
    });
  });
}
