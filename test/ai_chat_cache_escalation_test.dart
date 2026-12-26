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

    test('free tier recusando o cache cai pro envio normal', () async {
      final paths = <String>[];
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/cachedContents')) {
            return http.Response('{"error":"limit=0"}', 429);
          }
          return geminiAnswer('Resposta sem cache.');
        }),
      );
      final uniquePrefix =
          '$prefix livre ${DateTime.now().microsecondsSinceEpoch}';
      final answer = await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-free-tier'),
        prefix: uniquePrefix,
        suffix: 'Pergunta?',
      );
      expect(answer, 'Resposta sem cache.');
      expect(paths.where((p) => p.endsWith('/cachedContents')), hasLength(1));
      // Second question does not retry the refused cache creation.
      await client.generateTextWithCachedPrefix(
        config.copyWith(geminiApiKey: 'chave-free-tier'),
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
          return http.Response('{}', 429);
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
}
