import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/models/document_ai_chat.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/document_chat.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

LibraryDocument doc(String content) => LibraryDocument(
  id: 'doc-1',
  title: 'Episódio',
  content: content,
  extension: 'md',
  createdAt: DateTime.utc(2026, 12, 26),
  updatedAt: DateTime.utc(2026, 12, 26),
);

const config = AiSummaryConfig(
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('marcador de documento completo', () {
    test('colado no fim do parágrafo vira escalada e some do texto', () {
      final parsed = parseAiChatAnswer(
        'Não sei, isso não está no material que recebi. '
        '[[NEEDS_FULL_DOCUMENT]]',
      );
      expect(parsed.needsFullDocument, isTrue);
      expect(parsed.needsContext, isFalse);
      expect(parsed.text, isNot(contains('NEEDS_FULL_DOCUMENT')));
    });

    test('depois de responder de verdade não vira botão', () {
      final parsed = parseAiChatAnswer(
        'Ele rasga porque quer mudar o que estava previsto. '
        '[[NEEDS_FULL_DOCUMENT]]',
      );
      expect(parsed.needsFullDocument, isFalse);
      expect(parsed.text, isNot(contains('NEEDS_FULL_DOCUMENT')));
    });

    test('mensagem salva antiga limpa o marcador ao carregar', () {
      final message = AiChatMessage.fromJson({
        'id': 'm1',
        'role': 'assistant',
        'text': 'Não sei. [[NEEDS_FULL_DOCUMENT]]',
        'needsFullDocument': true,
        'createdAt': '2026-12-26T00:00:00Z',
      });
      expect(message.text, 'Não sei.');
      expect(message.needsFullDocument, isTrue);
      expect(message.toJson()['needsFullDocument'], isTrue);
    });
  });

  group('envio inteligente', () {
    final content =
        'INICIO-DISTANTE ${'enchimento ' * 8000}\n\n'
        'ANTES da cena, o sino tocou.\n\n'
        'Ele arrancou a folha de abril.\n\n'
        'DEPOIS da cena, guardou no bolso.\n\n'
        '${'enchimento ' * 8000}FIM-DISTANTE';

    test('trecho manda trecho + entorno, não o documento inteiro', () async {
      final prompts = <String>[];
      await answerDocumentQuestion(
        document: doc(content),
        summaryText: 'resumo salvo',
        attachments: const [],
        history: const [],
        question: 'pq ele arranca a folha',
        excerpt: 'Ele arrancou a folha de abril.',
        localeTag: 'pt-BR',
        budgetChars: 600000,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Resposta.';
        },
      );
      final prompt = prompts.single;
      expect(prompt, contains('Ele arrancou a folha de abril.'));
      expect(prompt, contains('ANTES da cena'));
      expect(prompt, contains('DEPOIS da cena'));
      expect(prompt, isNot(contains('INICIO-DISTANTE')));
      expect(prompt, isNot(contains('FIM-DISTANTE')));
      // The escalation protocol is offered exactly in this mode.
      expect(prompt, contains(aiChatNeedsFullDocumentMarker));
    });

    test('escalada manda o documento completo', () async {
      final prompts = <String>[];
      await answerDocumentQuestion(
        document: doc(content),
        summaryText: 'resumo salvo',
        attachments: const [],
        history: const [],
        question: 'pq ele arranca a folha',
        excerpt: 'Ele arrancou a folha de abril.',
        localeTag: 'pt-BR',
        budgetChars: 600000,
        forceFullDocument: true,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Resposta.';
        },
      );
      expect(prompts.single, contains('INICIO-DISTANTE'));
      expect(prompts.single, contains('FIM-DISTANTE'));
      expect(prompts.single, isNot(contains('resumo salvo')));
    });

    test('pergunta geral manda o inteiro pelo caminho com cache', () async {
      String? seenPrefix;
      String? seenSuffix;
      await answerDocumentQuestion(
        document: doc(content),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: 'Do que trata o episódio?',
        localeTag: 'pt-BR',
        budgetChars: 600000,
        generate: (_) async => fail('devia usar o prefixo cacheável'),
        generateWithPrefix: (prefix, suffix) async {
          seenPrefix = prefix;
          seenSuffix = suffix;
          return 'Resposta.';
        },
      );
      expect(seenPrefix, contains('INICIO-DISTANTE'));
      expect(seenPrefix, isNot(contains('Do que trata')));
      expect(seenSuffix, contains('Do que trata o episódio?'));
    });
  });

  group('cache de contexto do Gemini', () {
    final prefix = 'documento inteiro ' * 2000; // > 16k chars

    test('cria uma vez e reusa nas perguntas seguintes', () async {
      var creates = 0;
      final generateBodies = <Map<String, dynamic>>[];
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/cachedContents')) {
            creates++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['model'], 'models/${config.geminiModel}');
            expect(body['ttl'], '3600s');
            return http.Response(
              jsonEncode({
                'name': 'cachedContents/abc123',
                'expireTime': DateTime.now()
                    .add(const Duration(hours: 1))
                    .toUtc()
                    .toIso8601String(),
              }),
              200,
            );
          }
          generateBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return geminiAnswer('Resposta.');
        }),
      );
      final uniquePrefix = '$prefix ${DateTime.now().microsecondsSinceEpoch}';
      for (var i = 0; i < 2; i++) {
        final answer = await client.generateTextWithCachedPrefix(
          config,
          prefix: uniquePrefix,
          suffix: 'Pergunta $i?',
        );
        expect(answer, 'Resposta.');
      }
      expect(creates, 1);
      for (final body in generateBodies) {
        expect(body['cachedContent'], 'cachedContents/abc123');
        // Only the suffix is uploaded on a cache hit.
        expect(jsonEncode(body), isNot(contains('documento inteiro')));
      }
    });

    test('quota na criação cai pro envio normal', () async {
      // A free-tier key's cache-storage limit is zero: creation is
      // refused with 429 while plain generation on the same key
      // works. That quota is the cache's, not the account's, so the
      // question must still be answered — and the refusal remembered,
      // so the next question does not pay the doomed creation again.
      final paths = <String>[];
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/cachedContents')) {
            return http.Response('{"error":"quota"}', 429);
          }
          return geminiAnswer('Resposta sem cache.');
        }),
      );
      final uniquePrefix =
          '$prefix quota ${DateTime.now().microsecondsSinceEpoch}';
      final answer = await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-quota-criacao'),
        prefix: uniquePrefix,
        suffix: 'Pergunta?',
      );
      expect(answer, 'Resposta sem cache.');
      expect(paths.where((p) => p.endsWith('/cachedContents')), hasLength(1));
      await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-quota-criacao'),
        prefix: uniquePrefix,
        suffix: 'Outra?',
      );
      expect(paths.where((p) => p.endsWith('/cachedContents')), hasLength(1));
    });

    test('quota de geração propaga, na criação e no uso', () async {
      // Creation quota fell back to the plain send, and the plain
      // generation meets the account's real quota: that propagates.
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          return http.Response('{"error":"quota"}', 429);
        }),
      );
      await expectLater(
        client.generateTextWithCachedPrefix(
          config.copyWith(geminiApiKey: 'chave-quota-geracao'),
          prefix:
              '$prefix quota geração ${DateTime.now().microsecondsSinceEpoch}',
          suffix: 'Pergunta?',
        ),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.quota,
          ),
        ),
      );

      // Quota while *using* a good handle propagates without a
      // second, plain generation being bought.
      var generates = 0;
      final cachedClient = GeminiSummaryClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/cachedContents')) {
            return http.Response(
              jsonEncode({
                'name': 'cachedContents/bom',
                'expireTime': DateTime.now()
                    .add(const Duration(hours: 1))
                    .toUtc()
                    .toIso8601String(),
              }),
              200,
            );
          }
          generates++;
          return http.Response('{"error":"quota"}', 429);
        }),
      );
      await expectLater(
        cachedClient.generateTextWithCachedPrefix(
          config.copyWith(geminiApiKey: 'chave-quota-uso'),
          prefix: '$prefix quota uso ${DateTime.now().microsecondsSinceEpoch}',
          suffix: 'Pergunta?',
        ),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.quota,
          ),
        ),
      );
      expect(generates, 1);
    });

    test('cache recusado pelo provedor cai pro envio normal', () async {
      final paths = <String>[];
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/cachedContents')) {
            return http.Response('{"error":"unsupported"}', 400);
          }
          return geminiAnswer('Resposta sem cache.');
        }),
      );
      final uniquePrefix =
          '$prefix recusado ${DateTime.now().microsecondsSinceEpoch}';
      final answer = await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-cache-recusado'),
        prefix: uniquePrefix,
        suffix: 'Pergunta?',
      );
      expect(answer, 'Resposta sem cache.');
      expect(paths.where((p) => p.endsWith('/cachedContents')), hasLength(1));
      // Second question does not retry the refused cache creation.
      await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-cache-recusado'),
        prefix: uniquePrefix,
        suffix: 'Outra?',
      );
      expect(paths.where((p) => p.endsWith('/cachedContents')), hasLength(1));
    });

    test('handle expirado no uso cai pro envio normal', () async {
      var generateCalls = 0;
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/cachedContents')) {
            return http.Response(
              jsonEncode({
                'name': 'cachedContents/velho',
                'expireTime': DateTime.now()
                    .add(const Duration(hours: 1))
                    .toUtc()
                    .toIso8601String(),
              }),
              200,
            );
          }
          generateCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body.containsKey('cachedContent')) {
            return http.Response('{"error":"not found"}', 404);
          }
          return geminiAnswer('Resposta recuperada.');
        }),
      );
      final answer = await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-expirado'),
        prefix: '$prefix expirado ${DateTime.now().microsecondsSinceEpoch}',
        suffix: 'Pergunta?',
      );
      expect(answer, 'Resposta recuperada.');
      expect(generateCalls, 2);
    });
  });

  test('escalada re-pergunta sem duplicar a pergunta', () async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final document = await controller.createDocument(
      title: 'Episódio',
      content:
          '${'longe ' * 3000}\n\nEle arrancou a folha de abril.\n\n'
          '${'longe ' * 3000}',
    );
    final prompts = <String>[];
    final client = GeminiSummaryClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/cachedContents')) {
          // Cache refused by the provider: plain send, as before.
          return http.Response('{}', 400);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final parts =
            ((body['contents'] as List).first as Map)['parts'] as List;
        final prompt = (parts.first as Map)['text'] as String;
        prompts.add(prompt);
        return geminiAnswer(
          prompt.contains('The full document is provided')
              ? 'Agora sim: ele quer mudar o previsto.'
              : 'Não sei, isso não está no material que recebi. '
                    '[[NEEDS_FULL_DOCUMENT]]',
        );
      }),
    );
    Future<void> idle() async {
      for (var i = 0; i < 200; i++) {
        if (!controller.aiChatGeneration.isRunning(document.id)) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('chat generation never finished');
    }

    await controller.startAiChatQuestion(
      document: document,
      config: config,
      localeTag: 'pt-BR',
      question: 'pq ele arranca a folha',
      excerpt: 'Ele arrancou a folha de abril.',
      client: client,
    );
    await idle();
    var chat = controller.aiChatForDocument(document.id)!;
    expect(chat.messages.last.needsFullDocument, isTrue);
    expect(chat.messages.last.text, isNot(contains('NEEDS_FULL_DOCUMENT')));

    await controller.startAiChatQuestion(
      document: document,
      config: config,
      localeTag: 'pt-BR',
      question: 'pq ele arranca a folha',
      excerpt: 'Ele arrancou a folha de abril.',
      retryLastQuestion: true,
      forceFullDocument: true,
      client: client,
    );
    await idle();
    chat = controller.aiChatForDocument(document.id)!;
    expect(chat.messages.where((m) => m.role == AiChatRole.user), hasLength(1));
    expect(chat.messages.last.text, contains('Agora sim'));
    expect(prompts.last, contains('longe'));
    controller.dispose();
  });

  group('achados da re-revisão', () {
    test('admissão fora da lista antiga ainda vira botão', () {
      final parsed = parseAiChatAnswer(
        'Não consigo saber a partir do trecho fornecido. '
        '[[NEEDS_FULL_DOCUMENT]]',
      );
      expect(parsed.needsFullDocument, isTrue);
    });

    test('documento pequeno com trecho vai inteiro', () async {
      final prompts = <String>[];
      await answerDocumentQuestion(
        document: doc('Começo. Ele arrancou a folha de abril. Fim.'),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: 'pq ele arranca',
        excerpt: 'Ele arrancou a folha de abril.',
        localeTag: 'pt-BR',
        budgetChars: 600000,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Resposta.';
        },
      );
      expect(prompts.single, contains('The full document is provided'));
      expect(prompts.single, contains('Começo.'));
    });

    test('cache com corpo malformado cai pro envio normal', () async {
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/cachedContents')) {
            return http.Response('<html>erro do proxy</html>', 200);
          }
          return geminiAnswer('Resposta sem cache.');
        }),
      );
      final answer = await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-malformado'),
        prefix: 'documento ' * 2000,
        suffix: 'Pergunta?',
      );
      expect(answer, 'Resposta sem cache.');
    });
  });

  group('revisão pré-beta.2', () {
    test('admissões comuns em português viram botão', () {
      for (final admission in [
        'Não encontrei essa informação no material.',
        'Isso não aparece no trecho que recebi.',
        'Não há menção a isso no que foi fornecido.',
        'Estou sem informação para responder.',
      ]) {
        final parsed = parseAiChatAnswer('$admission [[NEEDS_FULL_DOCUMENT]]');
        expect(parsed.needsFullDocument, isTrue, reason: admission);
      }
    });

    test('marcador embrulhado em markdown não deixa **** visível', () {
      for (final wrapped in [
        '**[[NEEDS_FULL_DOCUMENT]]**',
        '*[[NEEDS_FULL_DOCUMENT]]*',
        '__[[NEEDS_FULL_DOCUMENT]]__',
        '`[[NEEDS_FULL_DOCUMENT]]`',
      ]) {
        final parsed = parseAiChatAnswer('Não encontrei. $wrapped');
        expect(parsed.needsFullDocument, isTrue, reason: wrapped);
        expect(parsed.text, 'Não encontrei.', reason: wrapped);
        expect(parsed.text, isNot(contains('*')), reason: wrapped);
      }
    });

    test('critério de escalada desconta trecho, não o entorno', () {
      // The escalation send discards the surroundings as duplication
      // inside the full document, so they must not count against
      // offering it: a borderline document the send fits would
      // otherwise never be offered.
      const budget = 100000;
      final exactFit = budget - aiChatPromptSkeletonChars - 10 - 20 - 500;
      expect(
        aiChatEscalationPossible(
          documentChars: exactFit,
          budgetChars: budget,
          questionChars: 10,
          excerptChars: 20,
        ),
        isTrue,
      );
      expect(
        aiChatEscalationPossible(
          documentChars: exactFit + 1,
          budgetChars: budget,
          questionChars: 10,
          excerptChars: 20,
        ),
        isFalse,
      );
    });

    test('documento limítrofe com entorno ainda oferece escalada', () async {
      // Fits the escalation send (surroundings discarded) but not
      // document + surroundings: the marker must be offered.
      final content =
          '${'enchimento ' * 4000}\n\nEle arrancou a folha de abril.\n\n'
          '${'enchimento ' * 4000}';
      const question = 'pq ele arranca a folha';
      const excerpt = 'Ele arrancou a folha de abril.';
      final budget =
          content.length +
          aiChatPromptSkeletonChars +
          'Episódio'.length +
          question.length +
          excerpt.length +
          1000;
      final prompts = <String>[];
      final answer = await answerDocumentQuestion(
        document: doc(content),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: question,
        excerpt: excerpt,
        localeTag: 'pt-BR',
        budgetChars: budget,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Não encontrei no trecho. [[NEEDS_FULL_DOCUMENT]]';
        },
      );
      expect(prompts.single, contains(aiChatNeedsFullDocumentMarker));
      expect(parseAiChatAnswer(answer).needsFullDocument, isTrue);
    });

    test('documento que nunca cabe não oferece nem aceita escalada', () async {
      final prompts = <String>[];
      final answer = await answerDocumentQuestion(
        document: doc('${'enchimento ' * 8000}Ele arrancou a folha.'),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: 'pq ele arranca',
        excerpt: 'Ele arrancou a folha.',
        localeTag: 'pt-BR',
        // Far below the document: escalation can never fit.
        budgetChars: 14000,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Não encontrei no trecho. [[NEEDS_FULL_DOCUMENT]]';
        },
      );
      // The marker was not offered in the prompt...
      expect(prompts.single, isNot(contains(aiChatNeedsFullDocumentMarker)));
      // ...and the unsolicited one does not become a flag/button.
      expect(answer, isNot(contains(aiChatNeedsFullDocumentMarker)));
      expect(parseAiChatAnswer(answer).needsFullDocument, isFalse);
    });

    test('escalada descarta o entorno duplicado e recalcula', () async {
      final content =
          'INICIO ${'enchimento ' * 3000}\n\nANTES-UNICO do sino.\n\n'
          'Ele arrancou a folha de abril.\n\nDEPOIS da cena.\n\n'
          '${'enchimento ' * 3000}FIM';
      const question = 'pq ele arranca a folha';
      const excerpt = 'Ele arrancou a folha de abril.';
      // Fits only once the surroundings (reserved next to the full
      // document before) are discarded as duplication.
      final budget =
          content.length +
          aiChatPromptSkeletonChars +
          'Episódio'.length +
          question.length +
          excerpt.length +
          1000;
      final prompts = <String>[];
      await answerDocumentQuestion(
        document: doc(content),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: question,
        excerpt: excerpt,
        localeTag: 'pt-BR',
        budgetChars: budget,
        forceFullDocument: true,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Resposta.';
        },
      );
      final prompt = prompts.single;
      expect(prompt, contains('The full document is provided'));
      expect(prompt, contains('INICIO'));
      expect(prompt, contains('FIM'));
      // The surroundings stretch travels once, inside the document.
      expect('ANTES-UNICO'.allMatches(prompt), hasLength(1));
    });

    test('extração tem teto de rodadas e chamadas', () async {
      var calls = 0;
      final answer = await answerDocumentQuestion(
        document: doc('palavra ' * 30000),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: 'Quem aparece?',
        localeTag: 'pt-BR',
        budgetChars: 14000,
        generate: (prompt) async {
          calls++;
          // Extracts as verbose as the parts themselves: without a
          // cap the rounds would repeat forever.
          return prompt.contains('extract only') ? 'extrato ' * 2500 : 'Ana.';
        },
      );
      expect(answer, 'Ana.');
      expect(calls, lessThanOrEqualTo(aiChatMaxExtractionCalls + 1));
    });

    test('extração amostra partes em vez de centenas de chamadas', () async {
      final prompts = <String>[];
      final answer = await answerDocumentQuestion(
        document: doc('palavra ' * 125000),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: 'Quem aparece?',
        localeTag: 'pt-BR',
        budgetChars: 14000,
        generate: (prompt) async {
          prompts.add(prompt);
          return prompt.contains('extract only') ? 'Ana aparece.' : 'Ana.';
        },
      );
      expect(answer, 'Ana.');
      expect(
        prompts.where((p) => p.contains('extract only')),
        hasLength(aiChatMaxExtractionCalls),
      );
      // The final prompt admits only a sample was read.
      expect(prompts.last, contains('capped sample'));
    });

    test('auth e rede na criação do cache caem pro envio normal', () async {
      for (final (key, failure) in [
        ('chave-auth-criacao', SummaryFailure.authentication),
        ('chave-rede-criacao', SummaryFailure.network),
      ]) {
        var generates = 0;
        final client = GeminiSummaryClient(
          client: MockClient((request) async {
            if (request.url.path.endsWith('/cachedContents')) {
              if (failure == SummaryFailure.authentication) {
                return http.Response('{}', 401);
              }
              throw http.ClientException('sem rede');
            }
            generates++;
            return geminiAnswer('Não devia gerar.');
          }),
        );
        // Cache is an optimization, never a dependency: a
        // cache-specific 403 or a transient network failure on
        // creation must not kill a question the plain send answers.
        final answer = await client.generateTextWithCachedPrefix(
          config.copyWith(geminiApiKey: key),
          prefix: 'documento ' * 2000,
          suffix: 'Pergunta?',
        );
        expect(answer, 'Não devia gerar.');
        expect(generates, 1);
      }
    });

    test('falha não-cache no uso propaga e mantém o handle', () async {
      var creates = 0;
      var cachedGenerates = 0;
      var failNext = true;
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/cachedContents')) {
            creates++;
            return http.Response(
              jsonEncode({
                'name': 'cachedContents/bom',
                'expireTime': DateTime.now()
                    .add(const Duration(hours: 1))
                    .toUtc()
                    .toIso8601String(),
              }),
              200,
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body.containsKey('cachedContent')) cachedGenerates++;
          if (failNext) {
            failNext = false;
            // Empty result: not the cache's fault.
            return http.Response(jsonEncode({'candidates': <Object>[]}), 200);
          }
          return geminiAnswer('Resposta com cache.');
        }),
      );
      final uniqueConfig = config.copyWith(geminiApiKey: 'chave-uso-vazio');
      final uniquePrefix =
          'documento inteiro ${DateTime.now().microsecondsSinceEpoch} ' * 1000;
      await expectLater(
        client.generateTextWithCachedPrefix(
          uniqueConfig,
          prefix: uniquePrefix,
          suffix: 'Pergunta?',
        ),
        throwsA(
          isA<SummaryException>().having(
            (e) => e.failure,
            'failure',
            SummaryFailure.emptyResult,
          ),
        ),
      );
      // The handle survived and no refusal was marked: the next
      // question reuses the same cache instead of recreating it or
      // falling back to a plain send.
      final answer = await client.generateTextWithCachedPrefix(
        uniqueConfig,
        prefix: uniquePrefix,
        suffix: 'Outra?',
      );
      expect(answer, 'Resposta com cache.');
      expect(creates, 1);
      expect(cachedGenerates, 2);
    });
  });
}
