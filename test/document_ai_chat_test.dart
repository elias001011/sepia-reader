import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/models/document_ai_chat.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/models/syncable.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/document_chat.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

LibraryDocument doc(String id, String title, String content) => LibraryDocument(
  id: id,
  title: title,
  content: content,
  extension: 'md',
  createdAt: DateTime.utc(2026, 12, 12),
  updatedAt: DateTime.utc(2026, 12, 12),
);

const geminiConfig = AiSummaryConfig(
  mode: AiSummaryMode.gemini,
  geminiApiKey: 'chave-de-teste',
  geminiConsentVersion: currentGeminiConsentVersion,
);

/// Fake Gemini: [answer] decides the reply from the prompt it received.
GeminiSummaryClient fakeGemini(String Function(String prompt) answer) {
  return GeminiSummaryClient(
    client: MockClient((request) async {
      // Explicit caching refused by the provider: the client must
      // fall back to a plain request carrying the whole prompt.
      if (request.url.path.endsWith('/cachedContents')) {
        return http.Response('{}', 400);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final contents = body['contents'] as List;
      final parts = (contents.first as Map)['parts'] as List;
      final prompt = (parts.first as Map)['text'] as String;
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'finishReason': 'STOP',
              'content': {
                'parts': [
                  {'text': answer(prompt)},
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

  group('modelo do chat', () {
    test('serializa mensagens, trecho, contexto e tombstone sem corpo', () {
      final now = DateTime.utc(2026, 12, 12, 23);
      final chat = DocumentAiChat(
        documentId: 'doc-1',
        messages: [
          AiChatMessage(
            id: 'm1',
            role: AiChatRole.user,
            text: 'Quem é ela?',
            excerpt: 'Ela entrou na sala.',
            createdAt: now,
          ),
          AiChatMessage(
            id: 'm2',
            role: AiChatRole.assistant,
            text: 'Não sei.',
            needsContext: true,
            provider: 'gemini',
            model: 'gemini-3.5-flash-lite',
            createdAt: now,
          ),
          AiChatMessage(
            id: 'm3',
            role: AiChatRole.context,
            text: 'Livro 1',
            contextTitles: const ['Livro 1'],
            createdAt: now,
          ),
        ],
        contextAttachments: [
          AiChatContextAttachment(
            documentId: 'doc-0',
            title: 'Livro 1',
            summaryText: 'Resumo do livro 1.',
            attachedAt: now,
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );
      final restored = DocumentAiChat.fromJson(
        jsonDecode(jsonEncode(chat.toJson())) as Map<String, dynamic>,
      );
      expect(restored.id, 'doc-1');
      expect(restored.messages, hasLength(3));
      expect(restored.messages.first.excerpt, 'Ela entrou na sala.');
      expect(restored.messages[1].needsContext, isTrue);
      expect(
        restored.contextAttachments.single.summaryText,
        contains('Resumo'),
      );
      expect(restored.lastUserMessage?.text, 'Quem é ela?');

      final tombstone = chat.copyWith(updatedAt: now, deletedAt: now);
      final tombstoneJson = tombstone.toJson();
      expect(tombstoneJson['messages'], isEmpty);
      expect(tombstoneJson['contextAttachments'], isEmpty);
      expect(jsonEncode(tombstoneJson), isNot(contains('Quem é ela')));
    });
  });

  group('marcador de contexto adicional', () {
    test('detecta e remove o marcador da resposta salva', () {
      final parsed = parseAiChatAnswer(
        'Não sei, isso não está no documento.\n[[NEEDS_CONTEXT]]',
      );
      expect(parsed.needsContext, isTrue);
      expect(parsed.text, 'Não sei, isso não está no documento.');
      expect(parsed.text, isNot(contains('NEEDS_CONTEXT')));
    });

    test('marcador colado no fim de resposta completa some sem botão', () {
      // The field case: model answered, then glued the marker on.
      final parsed = parseAiChatAnswer(
        'Ele rasga a folha porque quer arrancar o futuro do calendário. '
        '[[NEEDS_CONTEXT]]',
      );
      expect(parsed.needsContext, isFalse);
      expect(parsed.text, isNot(contains('NEEDS_CONTEXT')));
      expect(parsed.text, endsWith('calendário.'));
    });

    test('resposta completa com "não está" não vira pedido', () {
      final parsed = parseAiChatAnswer(
        'Ela não está em casa porque foi ao mercado com o Rio. '
        '[[NEEDS_CONTEXT]]',
      );
      expect(parsed.needsContext, isFalse);
      expect(parsed.text, isNot(contains('NEEDS_CONTEXT')));
    });

    test('marcador colado em não-sei vira pedido de contexto', () {
      final parsed = parseAiChatAnswer(
        'Não sei, isso não está no documento. [[NEEDS_CONTEXT]]',
      );
      expect(parsed.needsContext, isTrue);
      expect(parsed.text, 'Não sei, isso não está no documento.');
    });

    test('resposta normal não pede contexto', () {
      final parsed = parseAiChatAnswer('Ela é a irmã do narrador.');
      expect(parsed.needsContext, isFalse);
      expect(parsed.text, 'Ela é a irmã do narrador.');
    });
  });

  group('orçamento de contexto adicional', () {
    test('anexa só resumos, respeita o limite e avisa o que ficou fora', () {
      final now = DateTime.utc(2026, 12, 12);
      final plan = planAiChatContext(
        chosen: [
          doc('a', 'Livro A', 'texto inteiro A'),
          doc('b', 'Livro B', 'texto inteiro B'),
          doc('c', 'Livro C', 'texto inteiro C'),
          doc('d', 'Livro D', 'texto inteiro D'),
        ],
        summaryTextByDocumentId: {
          'a': 'x' * 60,
          'b': 'y' * 60,
          // c has no summary: never falls back to the full text.
        },
        alreadyAttachedIds: {'d'},
        alreadyAttachedChars: 0,
        // Each attachment costs text + title + label (60 + 7 + 80):
        // the same account the answer uses, so one fits in 200 and
        // the second does not — counting the text alone accepted
        // attachments the answer then dropped.
        budgetChars: 200,
        now: now,
      );
      expect(plan.attachments.map((a) => a.title), ['Livro A']);
      expect(plan.attachments.single.summaryText, 'x' * 60);
      expect(plan.overBudgetTitles, ['Livro B', 'Livro C']);
      expect(plan.alreadyAttachedTitles, ['Livro D']);
    });

    test('prompt instrui não inventar e a pedir contexto com o marcador', () {
      final prompt = aiChatPrompt(
        title: 'Livro 2',
        localeTag: 'pt-BR',
        mainContext: 'Conteúdo do livro 2.',
        mainIsSummary: false,
        attachments: [
          AiChatContextAttachment(
            documentId: 'doc-1',
            title: 'Livro 1',
            summaryText: 'Resumo do livro 1.',
            attachedAt: DateTime.utc(2026, 12, 12),
          ),
        ],
        history: const [],
        question: 'Quem é ela?',
        excerpt: 'Ela entrou na sala.',
      );
      expect(prompt, contains('do not know'));
      expect(prompt, contains(aiChatNeedsContextMarker));
      expect(prompt, contains('Resumo do livro 1.'));
      expect(prompt, contains('Ela entrou na sala.'));
      expect(prompt, contains('pt-BR'));
    });
  });

  group('pergunta sobre documento grande', () {
    test('orçamento local: resumo salvo em vez de extração', () async {
      final prompts = <String>[];
      final answer = await answerDocumentQuestion(
        document: doc('big', 'Grande', 'x' * 50000),
        summaryText: 'O resumo guardado.',
        attachments: const [],
        history: const [],
        question: 'Do que trata?',
        localeTag: 'pt-BR',
        budgetChars: 14000,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Resposta.';
        },
      );
      expect(answer, 'Resposta.');
      // Small (local-sized) budget: the saved summary alone, one
      // generation instead of many on-device extraction passes.
      expect(prompts, hasLength(1));
      expect(prompts.single, contains('O resumo guardado.'));
      expect(prompts.single.length, lessThan(14000));
    });

    test('sem resumo, extrai das partes sem prompt gigante', () async {
      final prompts = <String>[];
      final answer = await answerDocumentQuestion(
        document: doc('big', 'Grande', 'palavra ' * 8000),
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
      expect(prompts.length, greaterThan(2));
      for (final prompt in prompts) {
        expect(prompt.length, lessThan(16000));
      }
    });
  });

  group('episódio longo no Gemini', () {
    test(
      'documento de ~90 mil caracteres vai inteiro, com histórico',
      () async {
        final prompts = <String>[];
        final episode = 'O Liam olhou o calendário. ' * 3200; // ~90k
        final answer = await answerDocumentQuestion(
          document: doc('ep', 'Trinta e Um', episode),
          summaryText: 'Resumo que não deve substituir o episódio.',
          attachments: const [],
          history: [
            AiChatMessage(
              id: 'm1',
              role: AiChatRole.user,
              text: 'Como ele sabe as horas?',
              createdAt: DateTime.utc(2026, 12, 26),
            ),
            AiChatMessage(
              id: 'm2',
              role: AiChatRole.assistant,
              // Old saved answer with the leaked marker: it must not be
              // fed back, or the model learns to append it again.
              text: 'Pelo sino e pelos foguetes. [[NEEDS_CONTEXT]]',
              createdAt: DateTime.utc(2026, 12, 26),
            ),
          ],
          question: 'pq o Liam rasga o calendário',
          excerpt: 'Ele arrancou a folha de abril.',
          localeTag: 'pt-BR',
          budgetChars: aiChatBudgetChars(local: false),
          // Escalated: the user accepted sending the full document.
          forceFullDocument: true,
          generate: (prompt) async {
            prompts.add(prompt);
            return 'Porque quer arrancar o futuro da geladeira.';
          },
        );
        expect(answer, contains('futuro'));
        expect(prompts, hasLength(1));
        final prompt = prompts.single;
        expect(prompt, contains(episode.trim()));
        expect(prompt, isNot(contains('Resumo que não deve substituir')));
        expect(prompt, contains('Ele arrancou a folha de abril.'));
        expect(prompt, contains('pq o Liam rasga o calendário'));
        // The marker appears only in the instruction, never as an
        // example answer in the history.
        expect(prompt, isNot(contains('foguetes. [[')));
        expect(prompt, contains('do NOT append either marker'));
      },
    );
    test('trecho referenciado vai com o entorno, mesmo sem caber o doc', () async {
      final prompts = <String>[];
      final before = 'ANTES-UNICO: o calendário era da cuca de uva.\n\n';
      final passage = 'Ele arrancou a folha de abril.';
      final after = '\n\nDEPOIS-UNICO: guardou o papel amassado no bolso.';
      final content =
          '${'enchimento ' * 3000}$before$passage$after${' enchimento' * 3000}';
      await answerDocumentQuestion(
        document: doc('ep', 'Trinta e Um', content),
        summaryText: null,
        attachments: const [],
        history: const [],
        question: 'pq ele rasga o calendário',
        excerpt: passage,
        localeTag: 'pt-BR',
        budgetChars: 14000,
        generate: (prompt) async {
          prompts.add(prompt);
          return prompt.contains('extract only')
              ? 'Ele rasga a folha.'
              : 'Resposta.';
        },
      );
      final prompt = prompts.last;
      expect(prompt, contains(passage));
      expect(prompt, contains('ANTES-UNICO'));
      expect(prompt, contains('DEPOIS-UNICO'));
      expect(prompt, contains('Passage and its surroundings'));
    });
  });

  group('chat salvo no controlador', () {
    test(
      'pergunta, não-sei com marcador, anexa gerando resumo e re-pergunta',
      () async {
        final controller = AppController(updateChecker: offlineUpdateChecker());
        await controller.initialize();
        final book1 = await controller.createDocument(
          title: 'Livro 1',
          content: 'Ana nasceu em Lisboa e partiu para o mar.',
        );
        final book2 = await controller.createDocument(
          title: 'Livro 2',
          content: 'Ela voltou anos depois, sem dizer o nome.',
        );
        var asks = 0;
        final client = fakeGemini((prompt) {
          if (prompt.contains('Summarize')) {
            return 'Ana nasceu em Lisboa e partiu para o mar.';
          }
          asks++;
          if (prompt.contains('Summary of another document')) {
            return 'Ela é a Ana, do livro anterior.';
          }
          return 'Não sei, isso não está neste documento.\n'
              '[[NEEDS_CONTEXT]]';
        });

        await controller.startAiChatQuestion(
          document: book2,
          config: geminiConfig,
          localeTag: 'pt-BR',
          question: 'Quem é ela?',
          excerpt: 'Ela voltou anos depois',
          client: client,
        );
        await waitChatIdle(controller, book2.id);

        var chat = controller.aiChatForDocument(book2.id)!;
        expect(chat.messages, hasLength(2));
        expect(chat.messages.first.excerpt, 'Ela voltou anos depois');
        expect(chat.messages.last.needsContext, isTrue);
        expect(chat.messages.last.text, isNot(contains('NEEDS_CONTEXT')));
        expect(controller.summaryForDocument(book1.id), isNull);

        final plan = await controller.attachAiChatContext(
          document: book2,
          config: geminiConfig,
          localeTag: 'pt-BR',
          chosen: [book1],
          client: client,
        );
        expect(plan?.attachments.single.title, 'Livro 1');
        // The missing summary was generated and saved as book 1's own.
        expect(
          controller.summaryForDocument(book1.id)?.text,
          contains('Ana nasceu'),
        );
        chat = controller.aiChatForDocument(book2.id)!;
        expect(chat.contextAttachments.single.title, 'Livro 1');
        expect(
          chat.messages.where((m) => m.role == AiChatRole.context),
          hasLength(1),
        );
        // The last question was re-asked automatically, not duplicated.
        expect(
          chat.messages.where((m) => m.role == AiChatRole.user),
          hasLength(1),
        );
        expect(chat.messages.last.text, contains('Ana'));
        expect(asks, 2);

        // Saved chat survives a fresh controller over the same storage.
        final reopened = AppController(updateChecker: offlineUpdateChecker());
        await reopened.initialize();
        final restored = reopened.aiChatForDocument(book2.id)!;
        expect(restored.messages, hasLength(chat.messages.length));
        expect(restored.contextAttachments.single.title, 'Livro 1');
        reopened.dispose();

        // Deleting the chat tombstones it; deleting the document too.
        await controller.deleteDocumentAiChat(book2.id);
        expect(controller.aiChatForDocument(book2.id), isNull);
        controller.dispose();
      },
    );

    test('anexar espera resumo já gerando em vez de chamar de novo', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final main = await controller.createDocument(
        title: 'Livro 2',
        content: 'Ela voltou anos depois.',
      );
      final other = await controller.createDocument(
        title: 'Livro 1',
        content: 'Ana nasceu em Lisboa.',
      );
      var summarizeCalls = 0;
      final gate = Completer<void>();
      final client = GeminiSummaryClient(
        client: MockClient((request) async {
          summarizeCalls++;
          await gate.future;
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'finishReason': 'STOP',
                  'content': {
                    'parts': [
                      {'text': 'Resumo do Livro 1.'},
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
      controller.startSummaryGeneration(
        document: other,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: client,
      );
      final attaching = controller.attachAiChatContext(
        document: main,
        config: geminiConfig,
        localeTag: 'pt-BR',
        chosen: [other],
        client: client,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(summarizeCalls, 1);
      gate.complete();
      final plan = await attaching;
      expect(plan?.attachments.single.title, 'Livro 1');
      expect(summarizeCalls, 1);
      controller.dispose();
    });

    test('excluir o documento apaga o chat junto', () async {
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
        question: 'Do que trata?',
        client: fakeGemini((_) => 'De um texto.'),
      );
      await waitChatIdle(controller, document.id);
      expect(controller.aiChatForDocument(document.id), isNotNull);
      await controller.deleteDocument(document.id);
      expect(controller.aiChatForDocument(document.id), isNull);
      controller.dispose();
    });
  });

  group('correções da revisão', () {
    test('marcador no meio do texto não vira pedido de contexto', () {
      final parsed = parseAiChatAnswer(
        'O marcador [[NEEDS_CONTEXT]] é só um exemplo aqui.\n'
        'E a resposta continua depois dele.',
      );
      expect(parsed.needsContext, isFalse);
      // Protocol, never prose: stripped wherever it appears.
      expect(parsed.text, isNot(contains('NEEDS_CONTEXT')));
      final trailing = parseAiChatAnswer('Não sei.\n[[NEEDS_CONTEXT]]   ');
      expect(trailing.needsContext, isTrue);
      expect(trailing.text, 'Não sei.');
    });

    test('anexos orçados no Gemini não estouram o orçamento local', () async {
      final prompts = <String>[];
      final dropped = <String>[];
      final answer = await answerDocumentQuestion(
        document: doc('main', 'Principal', 'Texto principal.'),
        summaryText: null,
        attachments: [
          for (var i = 0; i < 5; i++)
            AiChatContextAttachment(
              documentId: 'doc-$i',
              title: 'Livro $i',
              summaryText: 'resumo $i ' * 800,
              attachedAt: DateTime.utc(2026, 12, 12),
            ),
        ],
        history: const [],
        question: 'Quem é ela?',
        localeTag: 'pt-BR',
        budgetChars: 10000,
        generate: (prompt) async {
          prompts.add(prompt);
          return 'Resposta.';
        },
        onAttachmentsDropped: dropped.addAll,
      );
      expect(answer, 'Resposta.');
      expect(prompts.single.length, lessThanOrEqualTo(10000));
      expect(dropped, isNotEmpty);
    });

    test('resumo principal gigante não vai inteiro pro prompt', () async {
      final prompts = <String>[];
      await answerDocumentQuestion(
        document: doc('big', 'Grande', 'palavra ' * 8000),
        summaryText: 'resumo enorme ' * 4000,
        attachments: const [],
        history: const [],
        question: 'Do que trata?',
        localeTag: 'pt-BR',
        budgetChars: 10000,
        generate: (prompt) async {
          prompts.add(prompt);
          return prompt.contains('extract only') ? 'Ana aparece.' : 'Ana.';
        },
      );
      for (final prompt in prompts) {
        expect(prompt.length, lessThanOrEqualTo(10000));
      }
      // Only a capped overview slice of it, never the whole thing.
      expect(prompts.last.length, lessThanOrEqualTo(10000));
      expect('resumo enorme'.allMatches(prompts.last).length, lessThan(400));
    });

    test(
      'trecho gigante e histórico com trecho gigante cabem no orçamento',
      () async {
        final prompts = <String>[];
        await answerDocumentQuestion(
          document: doc('main', 'Principal', 'Texto principal.'),
          summaryText: null,
          attachments: const [],
          history: [
            AiChatMessage(
              id: 'm1',
              role: AiChatRole.user,
              text: 'Pergunta anterior?',
              excerpt: 'trecho ' * 5000,
              createdAt: DateTime.utc(2026, 12, 12),
            ),
            AiChatMessage(
              id: 'm2',
              role: AiChatRole.assistant,
              text: 'Resposta anterior.',
              createdAt: DateTime.utc(2026, 12, 12),
            ),
          ],
          question: 'E agora?',
          excerpt: 'passagem ' * 5000,
          localeTag: 'pt-BR',
          budgetChars: 10000,
          generate: (prompt) async {
            prompts.add(prompt);
            return 'Resposta.';
          },
        );
        expect(prompts.single.length, lessThanOrEqualTo(10000));
      },
    );

    test('merge une mensagens dos dois aparelhos e tombstone vence', () {
      AiChatMessage message(String id, int minute) => AiChatMessage(
        id: id,
        role: AiChatRole.user,
        text: 'msg $id',
        createdAt: DateTime.utc(2026, 12, 12, 10, minute),
      );
      AiChatContextAttachment attachment(String id) => AiChatContextAttachment(
        documentId: id,
        title: id,
        summaryText: 'resumo $id',
        attachedAt: DateTime.utc(2026, 12, 12, 10),
      );
      final phone = DocumentAiChat(
        documentId: 'doc-1',
        messages: [message('a', 1), message('c', 3)],
        contextAttachments: [attachment('x')],
        createdAt: DateTime.utc(2026, 12, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 12, 10, 3),
      );
      final tablet = DocumentAiChat(
        documentId: 'doc-1',
        messages: [message('a', 1), message('b', 2)],
        contextAttachments: [attachment('y')],
        createdAt: DateTime.utc(2026, 12, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 12, 10, 2),
      );
      final merged = mergeDocumentAiChats(phone, tablet);
      expect(merged.messages.map((m) => m.id), ['a', 'b', 'c']);
      expect(
        merged.contextAttachments.map((a) => a.documentId),
        containsAll(['x', 'y']),
      );
      final tombstone = phone.copyWith(
        updatedAt: DateTime.utc(2026, 12, 12, 11),
        deletedAt: DateTime.utc(2026, 12, 12, 11),
      );
      expect(mergeDocumentAiChats(merged, tombstone).isDeleted, isTrue);
      expect(mergeDocumentAiChats(tombstone, merged).isDeleted, isTrue);
      // Recreated after the deletion: the newer live chat wins, with
      // only what was written after the tombstone (11:00).
      final recreated = DocumentAiChat(
        documentId: 'doc-1',
        messages: [
          AiChatMessage(
            id: 'z',
            role: AiChatRole.user,
            text: 'msg z',
            createdAt: DateTime.utc(2026, 12, 12, 12),
          ),
        ],
        contextAttachments: const [],
        createdAt: DateTime.utc(2026, 12, 12, 12),
        updatedAt: DateTime.utc(2026, 12, 12, 12),
      );
      final revived = mergeDocumentAiChats(tombstone, recreated);
      expect(revived.isDeleted, isFalse);
      expect(revived.messages.single.id, 'z');
    });

    test('apagar o chat e perguntar de novo recria a conversa', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final document = await controller.createDocument(
        title: 'Livro',
        content: 'Ana voltou anos depois.',
      );
      final client = fakeGemini((_) => 'Ela é a Ana.');
      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela?',
        client: client,
      );
      await waitChatIdle(controller, document.id);
      expect(controller.aiChatForDocument(document.id)?.messages, hasLength(2));

      await controller.deleteDocumentAiChat(document.id);
      expect(controller.aiChatForDocument(document.id), isNull);

      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem voltou?',
        client: client,
      );
      await waitChatIdle(controller, document.id);
      final chat = controller.aiChatForDocument(document.id)!;
      // Fresh conversation: only the new question and its answer.
      expect(chat.messages, hasLength(2));
      expect(chat.messages.first.text, 'Quem voltou?');
      expect(chat.contextAttachments, isEmpty);
      controller.dispose();
    });

    test('dois envios rápidos não duplicam a pergunta', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final document = await controller.createDocument(
        title: 'Livro',
        content: 'Ana voltou.',
      );
      final client = fakeGemini((_) => 'Ela é a Ana.');
      final first = controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela?',
        client: client,
      );
      final second = controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela?',
        client: client,
      );
      await Future.wait([first, second]);
      await waitChatIdle(controller, document.id);
      final chat = controller.aiChatForDocument(document.id)!;
      expect(
        chat.messages.where((m) => m.role == AiChatRole.user),
        hasLength(1),
      );
      controller.dispose();
    });

    test('resumo desatualizado é regenerado antes de anexar', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final book1 = await controller.createDocument(
        title: 'Livro 1',
        content: 'Ana nasceu em Lisboa.',
      );
      final book2 = await controller.createDocument(
        title: 'Livro 2',
        content: 'Ela voltou anos depois.',
      );
      await controller.saveDocumentSummary(
        document: book1,
        text: 'Resumo velho, de outra versão.',
        locale: 'pt-BR',
        provider: 'gemini',
        model: 'modelo',
      );
      await controller.updateDocument(
        book1.copyWith(content: 'Ana nasceu no Porto e partiu para o mar.'),
      );
      final editedBook1 = controller.documentById(book1.id)!;
      expect(
        controller.summaryForDocument(book1.id)!.isStaleFor(editedBook1),
        isTrue,
      );
      final client = fakeGemini(
        (prompt) => prompt.contains('Summarize')
            ? 'Ana nasceu no Porto e partiu para o mar.'
            : 'Ela é a Ana.',
      );
      final plan = await controller.attachAiChatContext(
        document: book2,
        config: geminiConfig,
        localeTag: 'pt-BR',
        chosen: [editedBook1],
        client: client,
      );
      expect(plan?.attachments.single.summaryText, contains('Porto'));
      expect(controller.summaryForDocument(book1.id)?.text, contains('Porto'));
      controller.dispose();
    });

    test('documento indisponível não cai na mensagem de orçamento', () {
      final plan = planAiChatContext(
        chosen: [doc('a', 'Livro A', 'texto')],
        summaryTextByDocumentId: const {},
        alreadyAttachedIds: const {},
        alreadyAttachedChars: 0,
        budgetChars: 100,
        now: DateTime.utc(2026, 12, 12),
        unavailableIds: {'a'},
      );
      expect(plan.unavailableTitles, ['Livro A']);
      expect(plan.overBudgetTitles, isEmpty);
    });
  });

  group('exclusão, tombstone e resumo desatualizado', () {
    /// Fake Gemini whose reply waits for [release], so a test can
    /// delete things while generation is genuinely in flight.
    GeminiSummaryClient blockingGemini(
      Completer<void> started,
      Completer<void> release,
      String Function(String prompt) answer,
    ) {
      return GeminiSummaryClient(
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final contents = body['contents'] as List;
          final parts = (contents.first as Map)['parts'] as List;
          final prompt = (parts.first as Map)['text'] as String;
          if (!started.isCompleted) started.complete();
          await release.future;
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'finishReason': 'STOP',
                  'content': {
                    'parts': [
                      {'text': answer(prompt)},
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

    Future<void> waitSummaryIdle(AppController controller, String id) async {
      for (var i = 0; i < 200; i++) {
        if (!controller.summaryGeneration.isRunning(id)) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('summary generation never finished');
    }

    test('merge filtra mensagens e anexos de antes do tombstone', () {
      AiChatMessage message(String id, int hour, int minute) => AiChatMessage(
        id: id,
        role: AiChatRole.user,
        text: 'msg $id',
        createdAt: DateTime.utc(2026, 12, 12, hour, minute),
      );
      AiChatContextAttachment attachment(String id, int hour, int minute) =>
          AiChatContextAttachment(
            documentId: id,
            title: id,
            summaryText: 'resumo $id',
            attachedAt: DateTime.utc(2026, 12, 12, hour, minute),
          );
      final deletedAt = DateTime.utc(2026, 12, 12, 11);
      final tombstone = DocumentAiChat(
        documentId: 'doc-1',
        messages: const [],
        contextAttachments: const [],
        createdAt: DateTime.utc(2026, 12, 12, 10),
        updatedAt: deletedAt,
        deletedAt: deletedAt,
      );
      // A live copy that outranks the tombstone but still carries the
      // deleted conversation inside it, plus genuinely new writing.
      final live = DocumentAiChat(
        documentId: 'doc-1',
        messages: [
          message('antes', 10, 59),
          message('na-hora', 11, 0),
          message('depois', 11, 1),
        ],
        contextAttachments: [
          attachment('velho', 11, 0),
          attachment('novo', 11, 2),
        ],
        createdAt: DateTime.utc(2026, 12, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 12, 12),
      );
      for (final merged in [
        mergeDocumentAiChats(tombstone, live),
        mergeDocumentAiChats(live, tombstone),
      ]) {
        expect(merged.isDeleted, isFalse);
        expect(merged.messages.map((m) => m.id), ['depois']);
        expect(merged.contextAttachments.map((a) => a.documentId), ['novo']);
      }
    });

    test('chat não responde do resumo principal desatualizado', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final document = await controller.createDocument(
        title: 'Grande',
        content: 'x' * 120000,
      );
      await controller.saveDocumentSummary(
        document: document,
        text: 'RESUMO VELHO DE OUTRA VERSÃO',
        locale: 'pt-BR',
        provider: 'gemini',
        model: 'modelo',
      );
      await controller.updateDocument(document.copyWith(content: 'y' * 120000));
      final edited = controller.documentById(document.id)!;
      expect(
        controller.summaryForDocument(document.id)!.isStaleFor(edited),
        isTrue,
      );
      final prompts = <String>[];
      await controller.startAiChatQuestion(
        document: edited,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Do que trata?',
        client: fakeGemini((prompt) {
          prompts.add(prompt);
          return prompt.contains('extract only') ? 'Ana aparece.' : 'Ana.';
        }),
      );
      await waitChatIdle(controller, document.id);
      // 120k characters fit whole in the Gemini budget now: the
      // current document itself goes in, never the stale summary.
      expect(prompts, hasLength(1));
      expect(prompts.single, contains('y' * 1000));
      expect(prompts.any((p) => p.contains('RESUMO VELHO')), isFalse);
      expect(
        controller.aiChatForDocument(document.id)?.messages.last.text,
        'Ana.',
      );
      controller.dispose();
    });

    test('excluir o documento cancela o chat em andamento', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final document = await controller.createDocument(
        title: 'Livro',
        content: 'Ana voltou.',
      );
      final started = Completer<void>();
      final release = Completer<void>();
      final accepted = await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem voltou?',
        client: blockingGemini(started, release, (_) => 'A Ana.'),
      );
      expect(accepted, isTrue);
      await started.future;
      // A second send while generating is refused, not queued.
      expect(
        await controller.startAiChatQuestion(
          document: document,
          config: geminiConfig,
          localeTag: 'pt-BR',
          question: 'Outra pergunta?',
          client: fakeGemini((_) => 'x'),
        ),
        isFalse,
      );
      await controller.deleteDocument(document.id);
      release.complete();
      await waitChatIdle(controller, document.id);
      expect(controller.documentById(document.id), isNull);
      expect(controller.aiChatForDocument(document.id), isNull);
      expect(controller.aiChatGeneration.jobFor(document.id), isNull);
      controller.dispose();
    });

    test('excluir pasta e multi-seleção cancelam os jobs', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final folder = await controller.createFolder(name: 'Pasta');
      final inFolder = await controller.createDocument(
        title: 'Na pasta',
        content: 'Texto.',
        folderId: folder.id,
      );
      final loose = await controller.createDocument(
        title: 'Solto',
        content: 'Texto.',
      );
      final startedChat = Completer<void>();
      final releaseChat = Completer<void>();
      await controller.startAiChatQuestion(
        document: inFolder,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Do que trata?',
        client: blockingGemini(startedChat, releaseChat, (_) => 'Resposta.'),
      );
      await startedChat.future;
      await controller.deleteFolder(folder.id);
      releaseChat.complete();
      await waitChatIdle(controller, inFolder.id);
      expect(controller.aiChatForDocument(inFolder.id), isNull);
      expect(controller.aiChatGeneration.jobFor(inFolder.id), isNull);

      final startedSummary = Completer<void>();
      final releaseSummary = Completer<void>();
      controller.startSummaryGeneration(
        document: loose,
        config: geminiConfig,
        localeTag: 'pt-BR',
        client: blockingGemini(
          startedSummary,
          releaseSummary,
          (_) => 'Resumo.',
        ),
      );
      await startedSummary.future;
      await controller.deleteEntries(documentIds: {loose.id});
      releaseSummary.complete();
      await waitSummaryIdle(controller, loose.id);
      expect(controller.summaryForDocument(loose.id), isNull);
      expect(controller.summaryGeneration.jobFor(loose.id), isNull);
      controller.dispose();
    });

    test(
      'excluir documento escolhido cancela o attach e não revive nada',
      () async {
        final controller = AppController(updateChecker: offlineUpdateChecker());
        await controller.initialize();
        final main = await controller.createDocument(
          title: 'Livro 2',
          content: 'Ela voltou anos depois.',
        );
        final chosen = await controller.createDocument(
          title: 'Livro 1',
          content: 'Ana nasceu em Lisboa.',
        );
        final started = Completer<void>();
        final release = Completer<void>();
        final attaching = controller.attachAiChatContext(
          document: main,
          config: geminiConfig,
          localeTag: 'pt-BR',
          chosen: [chosen],
          client: blockingGemini(started, release, (_) => 'Resumo do 1.'),
        );
        await started.future;
        await controller.deleteDocument(chosen.id);
        release.complete();
        await attaching;
        await waitChatIdle(controller, main.id);
        expect(controller.summaryForDocument(chosen.id), isNull);
        expect(controller.aiChatForDocument(main.id), isNull);
        expect(controller.aiChatGeneration.jobFor(main.id), isNull);
        controller.dispose();
      },
    );

    test('apagar o chat durante o attach não revive a conversa', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final main = await controller.createDocument(
        title: 'Livro 2',
        content: 'Ela voltou anos depois.',
      );
      final chosen = await controller.createDocument(
        title: 'Livro 1',
        content: 'Ana nasceu em Lisboa.',
      );
      await controller.startAiChatQuestion(
        document: main,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela?',
        client: fakeGemini((_) => 'Não sei.'),
      );
      await waitChatIdle(controller, main.id);
      expect(controller.aiChatForDocument(main.id), isNotNull);

      final started = Completer<void>();
      final release = Completer<void>();
      final attaching = controller.attachAiChatContext(
        document: main,
        config: geminiConfig,
        localeTag: 'pt-BR',
        chosen: [chosen],
        client: blockingGemini(started, release, (_) => 'Resumo do 1.'),
      );
      await started.future;
      await controller.deleteDocumentAiChat(main.id);
      release.complete();
      await attaching;
      await waitChatIdle(controller, main.id);
      expect(controller.aiChatForDocument(main.id), isNull);
      controller.dispose();
    });

    test(
      'tombstone de resumo mais novo que a geração bloqueia o save',
      () async {
        final controller = AppController(updateChecker: offlineUpdateChecker());
        await controller.initialize();
        final document = await controller.createDocument(
          title: 'Livro',
          content: 'Texto.',
        );
        await controller.saveDocumentSummary(
          document: document,
          text: 'Resumo original.',
          locale: 'pt-BR',
          provider: 'gemini',
          model: 'modelo',
        );
        final generationStartedAt = DateTime.now().toUtc().subtract(
          const Duration(minutes: 1),
        );
        await controller.deleteDocumentSummary(document.id);
        final saved = await controller.saveDocumentSummary(
          document: document,
          text: 'Resumo que chegou tarde.',
          locale: 'pt-BR',
          provider: 'gemini',
          model: 'modelo',
          generationStartedAt: generationStartedAt,
        );
        expect(saved, isFalse);
        expect(controller.summaryForDocument(document.id), isNull);
        // Regenerating after the deletion (start newer than the
        // tombstone) legitimately replaces it.
        final regenerated = await controller.saveDocumentSummary(
          document: document,
          text: 'Resumo novo.',
          locale: 'pt-BR',
          provider: 'gemini',
          model: 'modelo',
          generationStartedAt: DateTime.now().toUtc().add(
            const Duration(minutes: 1),
          ),
        );
        expect(regenerated, isTrue);
        expect(
          controller.summaryForDocument(document.id)?.text,
          'Resumo novo.',
        );
        controller.dispose();
      },
    );

    test('retry não duplica a pergunta no prompt', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final document = await controller.createDocument(
        title: 'Livro',
        content: 'Ana voltou anos depois.',
      );
      final prompts = <String>[];
      final client = fakeGemini((prompt) {
        prompts.add(prompt);
        return 'Ela é a Ana.';
      });
      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela, afinal?',
        client: client,
      );
      await waitChatIdle(controller, document.id);
      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela, afinal?',
        retryLastQuestion: true,
        client: client,
      );
      await waitChatIdle(controller, document.id);
      expect(prompts, hasLength(2));
      expect('Quem é ela, afinal?'.allMatches(prompts.last), hasLength(1));
      controller.dispose();
    });
  });
}
