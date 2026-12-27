import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/document_summary.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/screens/editor_screen.dart';
import 'package:sepia_reader/screens/summary_batch_sheet.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/local_model_catalog.dart';
import 'package:sepia_reader/services/ai/local_summary_types.dart';
import 'package:sepia_reader/services/ai/summary_batch.dart';
import 'package:sepia_reader/services/ai/summary_generation_manager.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/widgets/markdown_view.dart';
import 'package:sepia_reader/widgets/summary_batch_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

const geminiConfig = AiSummaryConfig(
  mode: AiSummaryMode.gemini,
  geminiApiKey: 'chave-de-teste',
  geminiConsentVersion: currentGeminiConsentVersion,
);

const localConfig = AiSummaryConfig(mode: AiSummaryMode.local);

/// Fake Gemini counting calls and concurrency, optionally gated and
/// optionally failing by document title (the prompt carries it).
class FakeGemini {
  int calls = 0;
  int active = 0;
  int maxActive = 0;
  final startedTitles = <String>[];
  Completer<void>? gate;
  int Function(String title)? statusFor;

  GeminiSummaryClient get client => GeminiSummaryClient(
    client: MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final contents = body['contents'] as List;
      final parts = (contents.first as Map)['parts'] as List;
      final prompt = (parts.first as Map)['text'] as String;
      final title = RegExp(r'Document title: (.+)')
          .firstMatch(prompt)!
          .group(1)!;
      calls++;
      active++;
      if (active > maxActive) maxActive = active;
      startedTitles.add(title);
      try {
        await gate?.future;
        final status = statusFor?.call(title) ?? 200;
        if (status != 200) return http.Response('{}', status);
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {'text': 'Resumo de $title.'},
                  ],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      } finally {
        active--;
      }
    }),
  );
}

class FakeLocalEngine implements LocalSummaryEngine {
  final installed = <String>{defaultLocalSummaryModelId};
  int calls = 0;
  int active = 0;
  int maxActive = 0;
  final startedTitles = <String>[];
  Completer<void>? gate;
  String? gateTitle;

  @override
  bool get supported => true;

  @override
  Future<bool> isInstalled(LocalSummaryModel model) async =>
      installed.contains(model.id);

  @override
  Future<void> download(
    LocalSummaryModel model, {
    void Function(int received, int total)? onProgress,
    SummaryCancelToken? cancelToken,
  }) async => installed.add(model.id);

  @override
  Future<void> delete(LocalSummaryModel model) async =>
      installed.remove(model.id);

  @override
  Future<List<String>> generateTexts({
    required LocalSummaryModel model,
    required List<String> prompts,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => [for (final _ in prompts) 'ok'];

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async {
    calls++;
    active++;
    if (active > maxActive) maxActive = active;
    startedTitles.add(document.title);
    try {
      if (gateTitle == null || gateTitle == document.title) {
        await gate?.future;
      }
      cancelToken?.throwIfCancelled();
      return 'Resumo local de ${document.title}.';
    } finally {
      active--;
    }
  }
}

Future<AppController> makeController(AiSummaryConfig config) async {
  final controller = AppController(updateChecker: offlineUpdateChecker());
  await controller.initialize();
  await controller.aiSummaryConfig.save(config);
  return controller;
}

Future<List<LibraryDocument>> makeDocs(
  AppController controller,
  List<String> titles,
) async => [
  for (final title in titles)
    await controller.createDocument(title: title, content: 'Texto de $title.'),
];

Future<void> waitBatchIdle(AppController controller) async {
  for (var i = 0; i < 300; i++) {
    if (!controller.summaryGeneration.hasActiveBatch) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('batch never finished');
}

Future<void> waitUntil(bool Function() condition, String what) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('never happened: $what');
}

SummaryGenerationJob batchItem(AppController controller, String documentId) =>
    controller.summaryGeneration.batch!.items.firstWhere(
      (item) => item.documentId == documentId,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('plano do lote (classificação pura)', () {
    LibraryDocument doc(String id, {String content = 'Texto.'}) =>
        LibraryDocument(
          id: id,
          title: id,
          content: content,
          extension: 'md',
          createdAt: DateTime.utc(2026, 12, 19),
          updatedAt: DateTime.utc(2026, 12, 19),
        );

    DocumentSummary summaryFor(LibraryDocument document, {bool stale = false}) {
      final now = DateTime.utc(2026, 12, 19);
      return DocumentSummary(
        documentId: document.id,
        text: 'resumo',
        locale: 'pt-BR',
        provider: 'gemini',
        model: 'm',
        sourceHash: stale
            ? 'outra-versao'
            : documentSummarySourceHash(document),
        createdAt: now,
        updatedAt: now,
      );
    }

    test('classifica novo, desatualizado, atualizado, gerando e vazio', () {
      final novo = doc('novo');
      final stale = doc('stale');
      final fresh = doc('fresh');
      final generating = doc('generating');
      final empty = doc('empty', content: '  ');
      final summaries = {
        'stale': summaryFor(stale, stale: true),
        'fresh': summaryFor(fresh),
      };
      SummaryBatchPlan plan(bool includeStale) => planSummaryBatch(
        [novo, stale, fresh, generating, empty],
        includeStale: includeStale,
        summaryFor: (id) => summaries[id],
        isGenerating: (id) => id == 'generating',
      );

      final withStale = plan(true);
      expect(withStale.entries.map((e) => e.category), [
        SummaryBatchCategory.generateNew,
        SummaryBatchCategory.generateStale,
        SummaryBatchCategory.skipUpToDate,
        SummaryBatchCategory.skipAlreadyGenerating,
        SummaryBatchCategory.skipEmpty,
      ]);
      expect(withStale.generateCount, 2);

      final withoutStale = plan(false);
      expect(
        withoutStale.entries[1].category,
        SummaryBatchCategory.skipStaleExcluded,
      );
      expect(withoutStale.generateCount, 1);
    });

    test('teto de 20 sem truncar: 20 cabe, 21 estoura inteiro', () {
      SummaryBatchPlan plan(int count) => planSummaryBatch(
        [for (var i = 0; i < count; i++) doc('doc-$i')],
        includeStale: true,
        summaryFor: (_) => null,
        isGenerating: (_) => false,
      );
      expect(plan(20).overCap, isFalse);
      expect(plan(21).overCap, isTrue);
      expect(plan(21).generateCount, 21);
    });

    test('falhas fatais são as que repetiriam em todo o lote', () {
      expect(isFatalSummaryFailure(SummaryFailure.quota), isTrue);
      expect(isFatalSummaryFailure(SummaryFailure.authentication), isTrue);
      expect(isFatalSummaryFailure(SummaryFailure.notConfigured), isTrue);
      expect(isFatalSummaryFailure(SummaryFailure.network), isFalse);
      expect(isFatalSummaryFailure(SummaryFailure.provider), isFalse);
      expect(isFatalSummaryFailure(SummaryFailure.emptyResult), isFalse);
    });

    test('classificação gigante tem teto de hashes', () {
      final docs = [for (var i = 0; i < 10; i++) doc('doc-$i')];
      final summaries = {for (final d in docs) d.id: summaryFor(d)};
      final plan = planSummaryBatch(
        docs,
        includeStale: true,
        summaryFor: (id) => summaries[id],
        isGenerating: (_) => false,
        maxHashes: 3,
      );
      expect(plan.truncated, isTrue);
      expect(plan.countOf(SummaryBatchCategory.unclassified), 7);
      expect(plan.countOf(SummaryBatchCategory.skipUpToDate), 3);
    });

    test('desatualizados acima do teto não truncam o plano', () {
      // Stale alone busting the cap must not truncate classification
      // (within the hash budget): the sheet shows exact counts and
      // its toggle can still exclude the stale ones. Truncating
      // here hid that toggle and blocked even a new-only batch.
      final docs = [for (var i = 0; i < 40; i++) doc('stale-$i'), doc('novo')];
      final summaries = {
        for (final d in docs.take(40)) d.id: summaryFor(d, stale: true),
      };
      final plan = planSummaryBatch(
        docs,
        includeStale: true,
        summaryFor: (id) => summaries[id],
        isGenerating: (_) => false,
      );
      expect(plan.truncated, isFalse);
      expect(plan.overCap, isTrue);
      expect(plan.countOf(SummaryBatchCategory.generateStale), 40);
      expect(plan.countOf(SummaryBatchCategory.generateNew), 1);
      final withoutStale = planSummaryBatch(
        docs,
        includeStale: false,
        summaryFor: (id) => summaries[id],
        isGenerating: (_) => false,
      );
      expect(withoutStale.truncated, isFalse);
      expect(withoutStale.generateCount, 1);
      expect(withoutStale.overCap, isFalse);
    });

    test('estimativa de chamadas conta partes e combinação', () {
      final short = doc('curto');
      final long = doc('longo', content: 'a' * 250000);
      expect(
        estimatedSummaryPasses([short, long], chunkChars: 100000),
        1 + 4, // curto: 1; longo: 3 partes + 1 combinação
      );
    });
  });

  group('lote no controller', () {
    test('acima do teto nada começa e nenhuma chamada é gasta', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, [
        for (var i = 0; i < 21; i++) 'Doc $i',
      ]);
      final fake = FakeGemini();
      final result = controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      expect(result, SummaryBatchStartResult.overCap);
      expect(controller.summaryGeneration.batch, isNull);
      expect(fake.calls, 0);
      controller.dispose();
    });

    test(
      'plano truncado sem desatualizados gera os novos e pula a cauda',
      () async {
        final controller = await makeController(geminiConfig);
        final summarized = await makeDocs(controller, [
          for (var i = 0; i < summaryBatchMaxClassifiedHashes + 1; i++)
            'Resumido $i',
        ]);
        for (final document in summarized) {
          await controller.saveDocumentSummary(
            document: document,
            text: 'Já tinha.',
            locale: 'pt-BR',
            provider: 'gemini',
            model: 'm',
          );
        }
        final novo = await controller.createDocument(
          title: 'Novo',
          content: 'Texto novo.',
        );
        final fake = FakeGemini();
        final result = controller.startSummaryBatch(
          documents: [...summarized, novo],
          includeStale: false,
          config: geminiConfig,
          localeTag: 'pt-BR',
          client: fake.client,
        );
        expect(result, SummaryBatchStartResult.started);
        await waitBatchIdle(controller);
        expect(fake.calls, 1);
        expect(
          batchItem(controller, summarized.last.id).skipReason,
          SummarySkipReason.unclassified,
        );
        expect(
          batchItem(controller, novo.id).state,
          SummaryGenerationState.done,
        );
        controller.dispose();
      },
    );

    test(
      'pula atualizado, vazio e desatualizado com toggle desligado',
      () async {
        final controller = await makeController(geminiConfig);
        final fresh = await controller.createDocument(
          title: 'Atualizado',
          content: 'Texto.',
        );
        await controller.saveDocumentSummary(
          document: fresh,
          text: 'Já tinha.',
          locale: 'pt-BR',
          provider: 'gemini',
          model: 'm',
        );
        final stale = await controller.createDocument(
          title: 'Desatualizado',
          content: 'Versão um.',
        );
        await controller.saveDocumentSummary(
          document: stale,
          text: 'Antigo.',
          locale: 'pt-BR',
          provider: 'gemini',
          model: 'm',
        );
        await controller.updateDocument(
          stale.copyWith(content: 'Versão dois.'),
        );
        final staleNow = controller.documentById(stale.id)!;
        final empty = await controller.createDocument(title: 'Vazio');
        final novo = await controller.createDocument(
          title: 'Novo',
          content: 'Texto novo.',
        );
        final fake = FakeGemini();

        final result = controller.startSummaryBatch(
          documents: [fresh, staleNow, empty, novo],
          includeStale: false,
          config: geminiConfig,
          localeTag: 'pt-BR',
          client: fake.client,
        );
        expect(result, SummaryBatchStartResult.started);
        await waitBatchIdle(controller);
        expect(fake.calls, 1);
        expect(
          batchItem(controller, fresh.id).skipReason,
          SummarySkipReason.upToDate,
        );
        expect(
          batchItem(controller, stale.id).skipReason,
          SummarySkipReason.staleExcluded,
        );
        expect(
          batchItem(controller, empty.id).skipReason,
          SummarySkipReason.empty,
        );
        expect(
          batchItem(controller, novo.id).state,
          SummaryGenerationState.done,
        );
        expect(controller.summaryForDocument(novo.id)?.text, 'Resumo de Novo.');
        expect(controller.summaryForDocument(stale.id)?.text, 'Antigo.');

        // Com o toggle ligado, o desatualizado regenera.
        final again = controller.startSummaryBatch(
          documents: [staleNow],
          includeStale: true,
          config: geminiConfig,
          localeTag: 'pt-BR',
          client: fake.client,
        );
        expect(again, SummaryBatchStartResult.started);
        await waitBatchIdle(controller);
        expect(
          controller.summaryForDocument(stale.id)?.text,
          'Resumo de Desatualizado.',
        );
        controller.dispose();
      },
    );

    test('Gemini roda 2 em paralelo, nunca 3', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C', 'D']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(() => fake.calls == 2, 'dois primeiros começam');
      expect(
        controller.summaryGeneration.batch!.items
            .where((i) => i.state == SummaryGenerationState.queued)
            .length,
        2,
      );
      fake.gate!.complete();
      await waitBatchIdle(controller);
      expect(fake.maxActive, 2);
      expect(controller.summaryGeneration.batch!.doneCount, 4);
      controller.dispose();
    });

    test('local roda 1 por vez', () async {
      final controller = await makeController(localConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final engine = FakeLocalEngine()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: localConfig,
        localeTag: 'pt-BR',
        localEngine: engine,
      );
      await waitUntil(() => engine.calls == 1, 'primeiro começa');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.calls, 1);
      engine.gate!.complete();
      await waitBatchIdle(controller);
      expect(engine.maxActive, 1);
      expect(controller.summaryGeneration.batch!.doneCount, 3);
      controller.dispose();
    });

    test('cancelar um da fila não gasta chamada nele', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(() => fake.calls == 2, 'dois rodando');
      controller.summaryGeneration.cancel(docs[2].id);
      expect(
        batchItem(controller, docs[2].id).state,
        SummaryGenerationState.cancelled,
      );
      fake.gate!.complete();
      await waitBatchIdle(controller);
      expect(fake.calls, 2);
      expect(controller.summaryForDocument(docs[2].id), isNull);
      expect(controller.summaryGeneration.batch!.doneCount, 2);
      controller.dispose();
    });

    test('cancelar o lote preserva os prontos', () async {
      final controller = await makeController(localConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final engine = FakeLocalEngine()
        ..gate = Completer<void>()
        ..gateTitle = 'B';
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: localConfig,
        localeTag: 'pt-BR',
        localEngine: engine,
      );
      await waitUntil(
        () =>
            batchItem(controller, docs[0].id).state ==
            SummaryGenerationState.done,
        'A pronto',
      );
      controller.summaryGeneration.cancelBatch();
      engine.gate!.complete();
      await waitBatchIdle(controller);
      expect(controller.summaryForDocument(docs[0].id), isNotNull);
      expect(
        batchItem(controller, docs[1].id).state,
        SummaryGenerationState.cancelled,
      );
      expect(
        batchItem(controller, docs[2].id).state,
        SummaryGenerationState.cancelled,
      );
      expect(engine.calls, 2);
      controller.dispose();
    });

    test(
      'falha num documento marca a linha e o lote segue; retry resolve',
      () async {
        final controller = await makeController(geminiConfig);
        final docs = await makeDocs(controller, ['A', 'B', 'C']);
        final fake = FakeGemini()
          ..statusFor = (title) => title == 'B' ? 500 : 200;
        controller.startSummaryBatch(
          documents: docs,
          includeStale: true,
          config: geminiConfig,
          localeTag: 'pt-BR',
          client: fake.client,
        );
        await waitBatchIdle(controller);
        expect(controller.summaryGeneration.batch!.doneCount, 2);
        expect(
          batchItem(controller, docs[1].id).state,
          SummaryGenerationState.failed,
        );
        expect(
          batchItem(controller, docs[1].id).failure,
          SummaryFailure.provider,
        );

        fake.statusFor = null;
        expect(
          controller.retrySummaryBatch(
            config: geminiConfig,
            localeTag: 'pt-BR',
            client: fake.client,
          ),
          isTrue,
        );
        await waitBatchIdle(controller);
        expect(controller.summaryGeneration.batch!.doneCount, 3);
        expect(controller.summaryForDocument(docs[1].id), isNotNull);
        controller.dispose();
      },
    );

    test('quota é fatal: para os pendentes sem gastar o resto', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C', 'D']);
      final fake = FakeGemini()..statusFor = (_) => 429;
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitBatchIdle(controller);
      expect(fake.calls, 2);
      final batch = controller.summaryGeneration.batch!;
      expect(batch.fatalFailure, SummaryFailure.quota);
      expect(batch.failedCount, 4);
      expect(
        batch.items.every((i) => i.failure == SummaryFailure.quota),
        isTrue,
      );

      // Retry depois de resolver retoma inclusive os que nem tentaram.
      fake.statusFor = null;
      expect(
        controller.retrySummaryBatch(
          config: geminiConfig,
          localeTag: 'pt-BR',
          client: fake.client,
        ),
        isTrue,
      );
      await waitBatchIdle(controller);
      expect(controller.summaryGeneration.batch!.doneCount, 4);
      controller.dispose();
    });

    test('revogar o consentimento no meio para os pendentes', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C', 'D']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(() => fake.calls == 2, 'dois já enviados');
      await controller.aiSummaryConfig.save(
        geminiConfig.copyWith(geminiConsent: false),
      );
      fake.gate!.complete();
      await waitBatchIdle(controller);
      // Os dois já enviados terminam; os pendentes não são enviados.
      expect(fake.calls, 2);
      final batch = controller.summaryGeneration.batch!;
      expect(batch.doneCount, 2);
      expect(batch.failedCount, 2);
      expect(batch.fatalFailure, SummaryFailure.notConfigured);
      controller.dispose();
    });

    test('individual durante o lote entra na fila atrás dele', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final solo = await controller.createDocument(
        title: 'Solo',
        content: 'Texto solo.',
      );
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(() => fake.calls == 2, 'lote rodando');
      controller.startSummaryGeneration(
        document: solo,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      expect(
        controller.summaryGeneration.jobFor(solo.id)?.state,
        SummaryGenerationState.queued,
      );
      fake.gate!.complete();
      await waitBatchIdle(controller);
      await waitUntil(
        () => controller.summaryForDocument(solo.id) != null,
        'solo termina',
      );
      expect(fake.startedTitles, ['A', 'B', 'C', 'Solo']);
      controller.dispose();
    });

    test('já gerando pula no lote sem segunda chamada', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryGeneration(
        document: docs[0],
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(() => fake.calls == 1, 'individual rodando');
      final result = controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      expect(result, SummaryBatchStartResult.started);
      expect(
        batchItem(controller, docs[0].id).skipReason,
        SummarySkipReason.alreadyGenerating,
      );
      fake.gate!.complete();
      await waitBatchIdle(controller);
      expect(fake.calls, 2);
      expect(controller.summaryForDocument(docs[0].id), isNotNull);
      expect(controller.summaryForDocument(docs[1].id), isNotNull);
      controller.dispose();
    });

    test('excluir durante o lote não revive documento nem resumo', () async {
      final controller = await makeController(localConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final engine = FakeLocalEngine()
        ..gate = Completer<void>()
        ..gateTitle = 'A';
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: localConfig,
        localeTag: 'pt-BR',
        localEngine: engine,
      );
      await waitUntil(() => engine.calls == 1, 'A gerando');
      await controller.deleteDocument(docs[0].id); // rodando
      await controller.deleteDocument(docs[2].id); // na fila
      engine.gate!.complete();
      await waitBatchIdle(controller);
      expect(controller.documentById(docs[0].id), isNull);
      expect(controller.summaryForDocument(docs[0].id), isNull);
      expect(controller.summaryForDocument(docs[2].id), isNull);
      expect(
        batchItem(controller, docs[0].id).state,
        SummaryGenerationState.cancelled,
      );
      expect(
        batchItem(controller, docs[2].id).state,
        SummaryGenerationState.cancelled,
      );
      expect(controller.summaryForDocument(docs[1].id), isNotNull);
      controller.dispose();
    });

    test('IA desligada ou sem consentimento não gera', () async {
      final controller = await makeController(const AiSummaryConfig());
      final docs = await makeDocs(controller, ['A']);
      expect(
        controller.startSummaryBatch(
          documents: docs,
          includeStale: true,
          config: const AiSummaryConfig(),
          localeTag: 'pt-BR',
        ),
        SummaryBatchStartResult.notReady,
      );
      expect(
        controller.startSummaryBatch(
          documents: docs,
          includeStale: true,
          config: const AiSummaryConfig(
            mode: AiSummaryMode.gemini,
            geminiApiKey: 'chave',
          ),
          localeTag: 'pt-BR',
        ),
        SummaryBatchStartResult.notReady,
      );
      expect(controller.summaryGeneration.batch, isNull);
      controller.dispose();
    });

    test('um lote por vez', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: [docs[0]],
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(() => fake.calls == 1, 'primeiro lote rodando');
      expect(
        controller.startSummaryBatch(
          documents: [docs[1]],
          includeStale: true,
          config: geminiConfig,
          localeTag: 'pt-BR',
          client: fake.client,
        ),
        SummaryBatchStartResult.alreadyRunning,
      );
      fake.gate!.complete();
      await waitBatchIdle(controller);
      controller.dispose();
    });
  });

  group('folha e card', () {
    Widget app(Widget home) => MaterialApp(
      locale: const Locale('pt'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: home),
    );

    testWidgets('confirmação mostra breakdown, chamadas e gera', (
      tester,
    ) async {
      final controller = await makeController(geminiConfig);
      final novo = await controller.createDocument(
        title: 'Novo',
        content: 'Texto.',
      );
      final fresh = await controller.createDocument(
        title: 'Atualizado',
        content: 'Texto.',
      );
      await controller.saveDocumentSummary(
        document: fresh,
        text: 'Já tinha.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: 'm',
      );
      final empty = await controller.createDocument(title: 'Vazio');
      final fake = FakeGemini()..gate = Completer<void>();

      await tester.pumpWidget(
        app(
          SummaryBatchSheet(
            controller: controller,
            documents: [novo, fresh, empty],
            client: fake.client,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.text('3 documentos na seleção, pastas incluídas'),
        findsOneWidget,
      );
      expect(find.text('1 sem resumo — gera'), findsOneWidget);
      expect(find.text('1 já atualizado — pula'), findsOneWidget);
      expect(find.text('1 vazio — pula, sem gastar chamada'), findsOneWidget);
      expect(find.textContaining('cerca de 1 chamada'), findsOneWidget);

      await tester.tap(find.text('Gerar 1 resumo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Virou o detalhe do lote, com a linha gerando.
      expect(find.text('Resumos em lote'), findsOneWidget);
      expect(find.text('Novo'), findsOneWidget);
      expect(find.text('Gerando…'), findsOneWidget);

      fake.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('1 de 1 prontos'), findsOneWidget);
      expect(find.text('Pronto'), findsOneWidget);
      controller.dispose();
    });

    testWidgets('acima do teto a folha pede selecionar menos', (tester) async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, [
        for (var i = 0; i < 21; i++) 'Doc $i',
      ]);
      await tester.pumpWidget(
        app(SummaryBatchSheet(controller: controller, documents: docs)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('acima do máximo de 20'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Gerar 21 resumos'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNull);
      controller.dispose();
    });

    testWidgets('sem IA pronta explica e leva à configuração', (tester) async {
      final controller = await makeController(const AiSummaryConfig());
      final doc = await controller.createDocument(
        title: 'Novo',
        content: 'Texto.',
      );
      await tester.pumpWidget(
        app(SummaryBatchSheet(controller: controller, documents: [doc])),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.textContaining('IA de resumo está desligada'),
        findsOneWidget,
      );
      expect(find.text('Configurar IA'), findsOneWidget);
      expect(find.text('Gerar 1 resumo'), findsNothing);
      controller.dispose();
    });

    testWidgets('card aparece, cancela um e abre o detalhe', (tester) async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.bottomCenter,
            child: SummaryBatchCard(
              controller: controller,
              client: fake.client,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Resumindo 0 de 3'), findsOneWidget);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('Na fila'), findsOneWidget);

      // Cancela o que está na fila (C) pelo próprio card.
      await tester.tap(find.byTooltip('Cancelar este resumo').last);
      await tester.pump();
      expect(
        batchItem(controller, docs[2].id).state,
        SummaryGenerationState.cancelled,
      );

      // Tocar no card abre o detalhe completo.
      await tester.tap(find.text('Resumindo 0 de 3'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Resumos em lote'), findsOneWidget);
      expect(find.text('Cancelar lote'), findsOneWidget);

      await tester.tap(find.text('Cancelar lote'));
      fake.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.summaryGeneration.hasActiveBatch, isFalse);
      controller.dispose();
    });

    testWidgets('card não diz prontos com cancelado no lote', (tester) async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B', 'C']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.bottomCenter,
            child: SummaryBatchCard(
              controller: controller,
              client: fake.client,
            ),
          ),
        ),
      );
      await tester.pump();
      // C está na fila; cancela ele e deixa A e B terminarem.
      controller.summaryGeneration.cancel(docs[2].id);
      fake.gate!.complete();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (!controller.summaryGeneration.hasActiveBatch) break;
      }
      expect(controller.summaryGeneration.batch!.doneCount, 2);
      expect(find.text('2 de 3 prontos'), findsOneWidget);
      expect(find.text('Resumos prontos'), findsNothing);
      controller.dispose();
    });

    testWidgets('card e folha cabem em 390px com reduced motion', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, [
        'Um título bem comprido de documento para apertar o card',
        'Outro documento com título comprido também',
        'Terceiro',
      ]);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(disableAnimations: true),
          child: app(
            Align(
              alignment: Alignment.bottomCenter,
              child: SummaryBatchCard(
                controller: controller,
                client: fake.client,
              ),
            ),
          ),
        ),
      );
      // Reduced motion: o card já está lá no primeiro frame.
      await tester.pump();
      expect(find.text('Resumindo 0 de 3'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Resumindo 0 de 3'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Resumos em lote'), findsOneWidget);
      expect(tester.takeException(), isNull);

      controller.summaryGeneration.cancelBatch();
      fake.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      controller.dispose();
    });

    testWidgets('seleção na biblioteca resume a subárvore da pasta', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'sepia.settings.v1': jsonEncode(
          const AppSettings(localeCode: 'pt_BR').toJson(),
        ),
      });
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final folder = await controller.createFolder(name: 'Pasta');
      final sub = await controller.createFolder(
        name: 'Subpasta',
        parentId: folder.id,
      );
      await controller.createDocument(
        title: 'Dentro',
        content: 'Texto.',
        folderId: sub.id,
      );
      await tester.pumpWidget(SepiaApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Pasta'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Resumir selecionados'));
      await tester.pumpAndSettle();
      // A pasta expande: o documento da subpasta entra na conta, e com
      // a IA desligada a folha explica em vez de gerar.
      expect(
        find.text('1 documento na seleção, pastas incluídas'),
        findsOneWidget,
      );
      expect(find.text('Configurar IA'), findsOneWidget);
    });
  });

  group('revisão pré-beta.2', () {
    Widget app(Widget home) => MaterialApp(
      locale: const Locale('pt'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: home),
    );

    test('regeneração individual reflete na linha do lote', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B']);
      final fake = FakeGemini()
        ..statusFor = (title) => title == 'A' ? 500 : 200;
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitBatchIdle(controller);
      expect(
        batchItem(controller, docs[0].id).state,
        SummaryGenerationState.failed,
      );
      expect(controller.summaryGeneration.batch!.failedCount, 1);

      // Regenerating A on its own: the batch line follows the run
      // and only settles done when it actually succeeds.
      fake.statusFor = null;
      controller.startSummaryGeneration(
        document: docs[0],
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(
        () =>
            batchItem(controller, docs[0].id).state ==
            SummaryGenerationState.done,
        'linha do lote vira done',
      );
      expect(controller.summaryGeneration.batch!.failedCount, 0);
      expect(controller.summaryForDocument(docs[0].id), isNotNull);
      controller.dispose();
    });

    test('regeneração que falha de novo não afirma falha resolvida', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A']);
      final fake = FakeGemini()..statusFor = (_) => 500;
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitBatchIdle(controller);
      controller.startSummaryGeneration(
        document: docs[0],
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(
        () =>
            batchItem(controller, docs[0].id).state ==
                SummaryGenerationState.failed &&
            !controller.summaryGeneration.isActive(docs[0].id),
        'linha volta a failed',
      );
      expect(controller.summaryGeneration.batch!.failedCount, 1);
      controller.dispose();
    });

    test('regeneração fatal não marca lote encerrado como parado', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A']);
      final fake = FakeGemini()..statusFor = (_) => 500;
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitBatchIdle(controller);
      expect(controller.summaryGeneration.batch!.fatalFailure, isNull);
      // The individual regeneration hits quota: the line fails with
      // it, but the already-finished batch was not "stopped".
      fake.statusFor = (_) => 429;
      controller.startSummaryGeneration(
        document: docs[0],
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitUntil(
        () =>
            batchItem(controller, docs[0].id).state ==
                SummaryGenerationState.failed &&
            !controller.summaryGeneration.isActive(docs[0].id),
        'linha volta a failed com quota',
      );
      expect(batchItem(controller, docs[0].id).failure, SummaryFailure.quota);
      expect(controller.summaryGeneration.batch!.fatalFailure, isNull);
      controller.dispose();
    });

    test('excluir resumo/documento reflete na linha do lote', () async {
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B']);
      final fake = FakeGemini()
        ..statusFor = (title) => title == 'A' ? 500 : 200;
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await waitBatchIdle(controller);
      expect(controller.summaryGeneration.batch!.failedCount, 1);
      expect(controller.summaryGeneration.batch!.doneCount, 1);

      // Deleting the failed one's summary: no retry left claiming
      // the failure, and deleting the done one's document drops
      // the done claim too.
      await controller.deleteDocumentSummary(docs[0].id);
      expect(
        batchItem(controller, docs[0].id).state,
        SummaryGenerationState.cancelled,
      );
      expect(controller.summaryGeneration.batch!.failedCount, 0);
      await controller.deleteDocument(docs[1].id);
      expect(
        batchItem(controller, docs[1].id).state,
        SummaryGenerationState.cancelled,
      );
      expect(controller.summaryGeneration.batch!.doneCount, 0);
      controller.dispose();
    });

    testWidgets('card reporta altura e editor deixa padding compensatório', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await makeController(geminiConfig);
      final docs = await makeDocs(controller, ['A', 'B']);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs,
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      final heights = <double>[];
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.bottomCenter,
            child: SummaryBatchCard(
              controller: controller,
              client: fake.client,
              onHeightChanged: heights.add,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(heights.last, greaterThan(80));

      // In the editor, the field's bottom padding grows by the
      // card's height plus its offset, so the end of the text can
      // scroll clear of it; the preview gets the same room.
      await tester.pumpWidget(
        app(EditorScreen(controller: controller, documentId: docs[0].id)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final field = tester.widget<TextField>(find.byType(TextField).last);
      final padding = field.decoration!.contentPadding! as EdgeInsets;
      expect(padding.bottom, greaterThan(24 + 80));

      await tester.tap(find.text('Visualizar'));
      await tester.pumpAndSettle();
      final preview = tester.widget<DocumentView>(
        find.byType(DocumentView).first,
      );
      expect(preview.padding.bottom, greaterThan(44 + 80));

      controller.summaryGeneration.cancelBatch();
      fake.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      controller.dispose();
    });

    testWidgets('biblioteca: última fileira rola pra cima do card', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'sepia.settings.v1': jsonEncode(
          const AppSettings(localeCode: 'pt_BR').toJson(),
        ),
      });
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      await controller.aiSummaryConfig.save(geminiConfig);
      final docs = await makeDocs(controller, [
        for (var i = 0; i < 30; i++) 'Doc $i',
      ]);
      final fake = FakeGemini()..gate = Completer<void>();
      controller.startSummaryBatch(
        documents: docs.take(2).toList(),
        includeStale: true,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: fake.client,
      );
      await tester.pumpWidget(SepiaApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('summary-batch-card')), findsOneWidget);

      // Scroll the library to its very end: the last document's
      // card must end above the floating batch card, not behind it.
      final scrollable = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      // Recent first: Doc 0 sits in the last row.
      final lastCard = find.text('Doc 0.md');
      expect(lastCard, findsOneWidget);
      final batchCard = find.byKey(const ValueKey('summary-batch-card'));
      expect(
        tester.getBottomLeft(lastCard).dy,
        lessThan(tester.getTopLeft(batchCard).dy),
      );
      expect(tester.takeException(), isNull);

      controller.summaryGeneration.cancelBatch();
      fake.gate!.complete();
      await tester.pump();
      // SepiaApp owns and disposes the controller.
    });

    testWidgets('detalhe do lote tem teto de linhas', (tester) async {
      final controller = await makeController(geminiConfig);
      controller.summaryGeneration.startBatch([
        for (var i = 0; i < 70; i++)
          SummaryBatchEntry.skipped(
            documentId: 'doc-$i',
            title: 'Doc $i',
            skipReason: SummarySkipReason.upToDate,
          ),
      ], parallelLimit: 1);
      await tester.pumpWidget(
        app(SummaryBatchSheet(controller: controller, openDetail: true)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('+10 documentos neste lote'), findsOneWidget);
      expect(find.text('Doc 69'), findsNothing);
      controller.dispose();
    });

    testWidgets('detalhe não esconde falha atrás de pulados', (tester) async {
      final controller = await makeController(geminiConfig);
      controller.summaryGeneration.startBatch([
        for (var i = 0; i < 70; i++)
          SummaryBatchEntry.skipped(
            documentId: 'doc-$i',
            title: 'Doc $i',
            skipReason: SummarySkipReason.upToDate,
          ),
        SummaryBatchEntry.generate(
          documentId: 'falhou',
          title: 'Falhou',
          run: (token, onProgress, onPhase) async =>
              throw const SummaryException(SummaryFailure.provider),
        ),
      ], parallelLimit: 1);
      await tester.pumpWidget(
        app(SummaryBatchSheet(controller: controller, openDetail: true)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The failed line came after 70 skipped ones in the selection;
      // the row cap must not hide it.
      expect(find.text('Falhou'), findsOneWidget);
      expect(find.text('+11 documentos neste lote'), findsOneWidget);
      controller.dispose();
    });
  });
}
