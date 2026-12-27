import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/document_chat.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/summary_batch.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

const geminiConfig = AiSummaryConfig(
  mode: AiSummaryMode.gemini,
  geminiApiKey: 'chave-de-teste',
  geminiConsentVersion: currentGeminiConsentVersion,
);

/// Fake Gemini counting summary calls; [gate] holds every reply
/// until released, [onSummaryCall] runs as each summary call lands.
GeminiSummaryClient fakeGemini({
  Completer<void>? gate,
  void Function(int summaryCalls)? onSummaryCall,
  String Function(String prompt)? answer,
}) {
  var summaryCalls = 0;
  return GeminiSummaryClient(
    client: MockClient((request) async {
      if (request.url.path.endsWith('/cachedContents')) {
        return http.Response('{}', 400);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final contents = body['contents'] as List;
      final parts = (contents.first as Map)['parts'] as List;
      final prompt = (parts.first as Map)['text'] as String;
      if (prompt.contains('Summarize')) {
        summaryCalls++;
        onSummaryCall?.call(summaryCalls);
      }
      if (gate != null) await gate.future;
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'finishReason': 'STOP',
              'content': {
                'parts': [
                  {'text': answer?.call(prompt) ?? 'Resumo gerado.'},
                ],
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );
}

/// Secure storage whose reads/writes can be held open, to observe
/// what the config cache says while a save is still in flight.
class _GatedSecureStorage extends FlutterSecureStorage {
  Completer<void>? readGate;
  Completer<void>? writeGate;
  String? stored;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final snapshot = stored;
    if (readGate != null) await readGate!.future;
    return snapshot;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (writeGate != null) await writeGate!.future;
    stored = value;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (writeGate != null) await writeGate!.future;
    stored = null;
  }
}

Future<void> waitUntil(bool Function() condition, String what) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('never happened: $what');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<AppController> makeController() async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.aiSummaryConfig.save(geminiConfig);
    return controller;
  }

  test('attach gera no máximo o teto do lote', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final chosen = [
      for (var i = 0; i < summaryBatchCap + 5; i++)
        await controller.createDocument(
          title: 'Livro $i',
          content: 'Texto $i.',
        ),
    ];
    var summaryCalls = 0;
    final plan = await controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: chosen,
      client: fakeGemini(onSummaryCall: (calls) => summaryCalls = calls),
    );
    expect(summaryCalls, summaryBatchCap);
    expect(plan!.attachments, hasLength(summaryBatchCap));
    expect(plan.overBudgetTitles, hasLength(5));
    expect(plan.unavailableTitles, isEmpty);
    controller.dispose();
  });

  test('attach não gera resumo que o orçamento já não comporta', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final big = await controller.createDocument(
      title: 'A',
      content: 'Texto grande.',
    );
    // Attachment budget on Gemini is 80000; this summary plus its
    // title and label fills it exactly.
    final budget = aiChatAttachmentBudgetChars(aiChatBudgetChars(local: false));
    await controller.saveDocumentSummary(
      document: big,
      text: 'x' * (budget - 80 - 1),
      locale: 'pt-BR',
      provider: 'gemini',
      model: 'm',
    );
    final missing = await controller.createDocument(
      title: 'Sem resumo',
      content: 'Texto.',
    );
    var summaryCalls = 0;
    final plan = await controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: [big, missing],
      client: fakeGemini(onSummaryCall: (calls) => summaryCalls = calls),
    );
    expect(summaryCalls, 0);
    expect(plan!.attachments.map((a) => a.title), ['A']);
    expect(plan.overBudgetTitles, ['Sem resumo']);
    controller.dispose();
  });

  test('attach para quando o resto não cabe nem o custo mínimo', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final big = await controller.createDocument(
      title: 'A',
      content: 'Texto grande.',
    );
    // Leaves 50 chars of attachment budget: not full, but less
    // than any candidate's minimum cost (title + label + a
    // one-character summary). Generating into that remainder paid
    // for summary after summary the plan then discarded, because
    // a discarded summary never spends the remainder.
    final budget = aiChatAttachmentBudgetChars(aiChatBudgetChars(local: false));
    await controller.saveDocumentSummary(
      document: big,
      text: 'x' * (budget - 80 - 1 - 50),
      locale: 'pt-BR',
      provider: 'gemini',
      model: 'm',
    );
    final missing = [
      for (var i = 0; i < 3; i++)
        await controller.createDocument(
          title: 'Sem resumo $i',
          content: 'Texto $i.',
        ),
    ];
    var summaryCalls = 0;
    final plan = await controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: [big, ...missing],
      client: fakeGemini(onSummaryCall: (calls) => summaryCalls = calls),
    );
    expect(summaryCalls, 0);
    expect(plan!.attachments.map((a) => a.title), ['A']);
    expect(plan.overBudgetTitles, [
      'Sem resumo 0',
      'Sem resumo 1',
      'Sem resumo 2',
    ]);
    controller.dispose();
  });

  test('job reaproveitado não gasta o teto de gerações do attach', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final chosen = [
      for (var i = 0; i < summaryBatchCap + 1; i++)
        await controller.createDocument(
          title: 'Livro $i',
          content: 'Texto $i.',
        ),
    ];
    final gate = Completer<void>();
    var summaryCalls = 0;
    final client = fakeGemini(
      gate: gate,
      onSummaryCall: (calls) => summaryCalls = calls,
    );
    // The first candidate is already generating on its own when the
    // attach starts: reusing that job is free, so the attach still
    // gets its whole cap for the other twenty.
    controller.startSummaryGeneration(
      document: chosen.first,
      config: geminiConfig,
      localeTag: 'pt-BR',
      client: client,
    );
    await waitUntil(() => summaryCalls == 1, 'resumo externo enviado');
    final attaching = controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: chosen,
      client: client,
    );
    // Let the attach reach the reused job and wait on it.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    gate.complete();
    final plan = await attaching;
    expect(summaryCalls, summaryBatchCap + 1);
    expect(plan!.attachments, hasLength(summaryBatchCap + 1));
    expect(plan.overBudgetTitles, isEmpty);
    controller.dispose();
  });

  test('revogação vale já durante a escrita da config', () async {
    final storage = _GatedSecureStorage();
    final store = AiSummaryConfigStore(storage: storage);
    await store.save(geminiConfig);
    expect((await store.load()).geminiReady, isTrue);

    // The guard revalidates through load() before every send: a
    // revocation whose secure-storage write is still in flight
    // must already be what load() answers.
    storage.writeGate = Completer<void>();
    final saving = store.save(geminiConfig.copyWith(geminiConsent: false));
    expect((await store.load()).geminiConsent, isFalse);
    storage.writeGate!.complete();
    await saving;
    storage.writeGate = null;

    await store.save(geminiConfig);
    storage.writeGate = Completer<void>();
    final clearing = store.clear();
    expect((await store.load()).geminiReady, isFalse);
    storage.writeGate!.complete();
    await clearing;
  });

  test('load em voo não sobrescreve a config salva no meio', () async {
    final storage = _GatedSecureStorage()
      ..stored = jsonEncode(geminiConfig.toJson());
    final store = AiSummaryConfigStore(storage: storage);
    storage.readGate = Completer<void>();
    final loading = store.load();
    await store.save(geminiConfig.copyWith(geminiConsent: false));
    storage.readGate!.complete();
    // The read found the pre-revocation config; answering with it
    // (and caching it) would silently un-revoke.
    expect((await loading).geminiConsent, isFalse);
    expect((await store.load()).geminiConsent, isFalse);
  });

  test('resumo do attach entra na fila compartilhada', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final candidate = await controller.createDocument(
      title: 'Candidato',
      content: 'Texto do candidato.',
    );
    final gate = Completer<void>();
    var summaryCalls = 0;
    final client = fakeGemini(
      gate: gate,
      onSummaryCall: (calls) => summaryCalls = calls,
    );
    final attaching = controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: [candidate],
      client: client,
    );
    await waitUntil(() => summaryCalls == 1, 'resumo do attach enviado');
    // Registered like any summary generation: visible in the shared
    // queue, and a second request for the same document joins it
    // instead of paying for another call.
    expect(controller.summaryGeneration.isActive(candidate.id), isTrue);
    controller.startSummaryGeneration(
      document: candidate,
      config: geminiConfig,
      localeTag: 'pt-BR',
      client: client,
    );
    gate.complete();
    final plan = await attaching;
    expect(summaryCalls, 1);
    expect(plan!.attachments, hasLength(1));
    controller.dispose();
  });

  test('excluir resumo do candidato no meio impede o attach', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final slow = await controller.createDocument(
      title: 'Lento',
      content: 'Texto lento.',
    );
    final candidate = await controller.createDocument(
      title: 'Candidato',
      content: 'Texto do candidato.',
    );
    final gate = Completer<void>();
    var summaryCalls = 0;
    final attaching = controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: [slow, candidate],
      client: fakeGemini(
        gate: gate,
        onSummaryCall: (calls) => summaryCalls = calls,
      ),
    );
    await waitUntil(() => summaryCalls == 1, 'primeiro resumo enviado');
    // Deleting the candidate's summary while the attach is still
    // generating the previous one: the attach must not regenerate
    // and send exactly what was just deleted.
    await controller.deleteDocumentSummary(candidate.id);
    gate.complete();
    final plan = await attaching;
    expect(summaryCalls, 1);
    expect(controller.summaryForDocument(candidate.id), isNull);
    expect(plan!.attachments.map((a) => a.title), ['Lento']);
    expect(plan.unavailableTitles, ['Candidato']);
    controller.dispose();
  });

  test('revogar consentimento para o próximo envio do attach', () async {
    final controller = await makeController();
    final main = await controller.createDocument(
      title: 'Principal',
      content: 'Texto principal.',
    );
    final first = await controller.createDocument(
      title: 'Um',
      content: 'Texto um.',
    );
    final second = await controller.createDocument(
      title: 'Dois',
      content: 'Texto dois.',
    );
    final gate = Completer<void>();
    var summaryCalls = 0;
    final attaching = controller.attachAiChatContext(
      document: main,
      config: geminiConfig,
      localeTag: 'pt-BR',
      chosen: [first, second],
      client: fakeGemini(
        gate: gate,
        onSummaryCall: (calls) => summaryCalls = calls,
      ),
    );
    await waitUntil(() => summaryCalls == 1, 'primeiro resumo enviado');
    await controller.aiSummaryConfig.save(
      geminiConfig.copyWith(geminiConsent: false),
    );
    gate.complete();
    await attaching;
    // The send already on the wire finished; the next candidate's
    // summary was never sent under the revoked consent.
    expect(summaryCalls, 1);
    expect(controller.summaryForDocument(first.id), isNotNull);
    expect(controller.summaryForDocument(second.id), isNull);
    expect(
      controller.aiChatGeneration.jobFor(main.id)?.failure,
      SummaryFailure.notConfigured,
    );
    controller.dispose();
  });

  test('revogar consentimento para os próximos chunks do resumo', () async {
    final controller = await makeController();
    // Over the 100k chunk size: summarizing sends part 1, part 2,
    // then the combine — revoking after part 1 must stop part 2.
    final document = await controller.createDocument(
      title: 'Longo',
      content: List.filled(4000, 'Uma frase do documento longo.').join('\n\n'),
    );
    final gate = Completer<void>();
    var summaryCalls = 0;
    controller.startSummaryGeneration(
      document: document,
      config: geminiConfig,
      localeTag: 'pt-BR',
      client: fakeGemini(
        gate: gate,
        onSummaryCall: (calls) => summaryCalls = calls,
      ),
    );
    await waitUntil(() => summaryCalls == 1, 'primeiro chunk enviado');
    await controller.aiSummaryConfig.save(
      geminiConfig.copyWith(mode: AiSummaryMode.off),
    );
    gate.complete();
    await waitUntil(
      () => !controller.summaryGeneration.isActive(document.id),
      'job termina',
    );
    expect(summaryCalls, 1);
    expect(controller.summaryForDocument(document.id), isNull);
    expect(
      controller.summaryGeneration.jobFor(document.id)?.failure,
      SummaryFailure.notConfigured,
    );
    controller.dispose();
  });

  test('admissão óbvia sem marcador de contexto vira botão', () {
    final parsed = parseAiChatAnswer(
      'Não tenho informações suficientes no material para responder '
      'isso.\n[[NEEDS_CONTEXT]]',
    );
    expect(parsed.needsContext, isTrue);
    final answered = parseAiChatAnswer(
      'Ela guardou as informações suficientes na gaveta e saiu.\n'
      '[[NEEDS_CONTEXT]]',
    );
    expect(answered.needsContext, isFalse);
  });
}
