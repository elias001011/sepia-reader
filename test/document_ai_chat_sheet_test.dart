import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/document_ai_chat.dart';
import 'package:sepia_reader/screens/document_ai_chat_sheet.dart';
import 'package:sepia_reader/screens/document_summary_sheet.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

Widget app(Widget home) => MaterialApp(
  locale: const Locale('pt'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: home),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('tela de resumo oferece abrir o chat', (tester) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final document = await controller.createDocument(
      title: 'Livro',
      content: 'Um texto qualquer.',
    );
    await tester.pumpWidget(
      app(
        DocumentSummarySheet(controller: controller, documentId: document.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Perguntar à IA'), findsOneWidget);
    await tester.tap(find.text('Perguntar à IA'));
    await tester.pumpAndSettle();
    expect(find.text('Chat sobre o documento'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('chat mostra trecho anexado, conversa salva e botão de '
      'contexto quando a IA não sabe', (tester) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.aiSummaryConfig.save(
      const AiSummaryConfig(
        mode: AiSummaryMode.gemini,
        geminiApiKey: 'chave-de-teste',
        geminiConsentVersion: currentGeminiConsentVersion,
      ),
    );
    final document = await controller.createDocument(
      title: 'Livro 2',
      content: 'Ela voltou anos depois.',
    );
    // Seed a saved conversation ending in a needs-context answer.
    final client = GeminiSummaryClient(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {
                      'text':
                          'Não sei, isso não está neste documento.\n'
                          '[[NEEDS_CONTEXT]]',
                    },
                  ],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    await controller.startAiChatQuestion(
      document: document,
      config: await controller.aiSummaryConfig.load(),
      localeTag: 'pt-BR',
      question: 'Quem é ela?',
      excerpt: 'Ela voltou anos depois',
      client: client,
    );
    for (
      var i = 0;
      i < 100 && controller.aiChatGeneration.isRunning(document.id);
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(
      controller.aiChatForDocument(document.id)?.messages.last.role,
      AiChatRole.assistant,
    );

    await tester.pumpWidget(
      app(
        DocumentAiChatSheet(
          controller: controller,
          documentId: document.id,
          initialExcerpt: 'Trecho marcado na leitura',
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Quem é ela?'), findsOneWidget);
    expect(find.textContaining('Não sei'), findsOneWidget);
    expect(find.textContaining('NEEDS_CONTEXT'), findsNothing);
    expect(find.text('Enviar contexto adicional'), findsOneWidget);
    // The passage picked in reading mode is attached and removable.
    expect(find.text('Trecho marcado na leitura'), findsOneWidget);
    expect(find.byTooltip('Remover trecho'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('botão de contexto adicional desabilita durante a geração', (
    tester,
  ) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.aiSummaryConfig.save(
      const AiSummaryConfig(
        mode: AiSummaryMode.gemini,
        geminiApiKey: 'chave-de-teste',
        geminiConsentVersion: currentGeminiConsentVersion,
      ),
    );
    final document = await controller.createDocument(
      title: 'Livro 2',
      content: 'Ela voltou anos depois.',
    );
    GeminiSummaryClient clientAnswering(String text) => GeminiSummaryClient(
      client: MockClient(
        (_) async => http.Response(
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
        ),
      ),
    );
    await controller.startAiChatQuestion(
      document: document,
      config: await controller.aiSummaryConfig.load(),
      localeTag: 'pt-BR',
      question: 'Quem é ela?',
      client: clientAnswering('Não sei.\n[[NEEDS_CONTEXT]]'),
    );
    for (
      var i = 0;
      i < 100 && controller.aiChatGeneration.isRunning(document.id);
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(
      controller.aiChatForDocument(document.id)?.messages.last.needsContext,
      isTrue,
    );

    // The same question generating again (a retry): the context
    // button on its needs-context answer must be disabled, not a
    // tap that silently does nothing after the picker. A newer
    // question would hide the button instead — attaching re-asks
    // the last question, so it only belongs on that answer.
    final release = Completer<void>();
    final blocking = GeminiSummaryClient(
      client: MockClient((_) async {
        await release.future;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {'text': 'Ela é a Ana.'},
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
    await controller.startAiChatQuestion(
      document: document,
      config: await controller.aiSummaryConfig.load(),
      localeTag: 'pt-BR',
      question: 'Quem é ela?',
      retryLastQuestion: true,
      client: blocking,
    );
    expect(controller.aiChatGeneration.isRunning(document.id), isTrue);

    await tester.pumpWidget(
      app(
        DocumentAiChatSheet(
          controller: controller,
          documentId: document.id,
          client: blocking,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Enviar contexto adicional'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(button.onPressed, isNull);

    release.complete();
    for (
      var i = 0;
      i < 100 && controller.aiChatGeneration.isRunning(document.id);
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    controller.dispose();
  });

  group('escalada pré-beta.2', () {
    Future<AppController> seededController() async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      await controller.aiSummaryConfig.save(
        const AiSummaryConfig(
          mode: AiSummaryMode.gemini,
          geminiApiKey: 'chave-de-teste',
          geminiConsentVersion: currentGeminiConsentVersion,
        ),
      );
      return controller;
    }

    GeminiSummaryClient fakeClient(
      List<String> prompts,
      String? Function(String prompt) answer,
    ) => GeminiSummaryClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/cachedContents')) {
          return http.Response('{}', 400);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final parts =
            ((body['contents'] as List).first as Map)['parts'] as List;
        final prompt = (parts.first as Map)['text'] as String;
        prompts.add(prompt);
        final text = answer(prompt);
        if (text == null) return http.Response('{}', 500);
        return http.Response(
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
      }),
    );

    Future<void> idle(WidgetTester tester, AppController c, String id) async {
      for (var i = 0; i < 200 && c.aiChatGeneration.isRunning(id); i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    testWidgets('retry não herda escalada de pergunta antiga', (tester) async {
      final controller = await seededController();
      // runAsync: persisting a document this size yields on a
      // zero timer, which fake-async never fires while the test
      // body itself is awaiting the write.
      final document = (await tester.runAsync(
        () => controller.createDocument(
          title: 'Episódio',
          content:
              '${'longe ' * 6000}\n\nEle arrancou a folha de abril.\n\n'
              '${'longe ' * 6000}',
        ),
      ))!;
      final config = await controller.aiSummaryConfig.load();
      final prompts = <String>[];
      var failSecond = true;
      final client = fakeClient(prompts, (prompt) {
        // The current question ends the prompt; the history above it
        // also mentions "pergunta um" on later questions.
        if (prompt.trim().endsWith('pergunta um')) {
          return 'Não encontrei no trecho. [[NEEDS_FULL_DOCUMENT]]';
        }
        if (failSecond) {
          failSecond = false;
          return null;
        }
        return 'Resposta dois.';
      });
      await controller.startAiChatQuestion(
        document: document,
        config: config,
        localeTag: 'pt-BR',
        question: 'pergunta um',
        excerpt: 'Ele arrancou a folha de abril.',
        client: client,
      );
      await idle(tester, controller, document.id);
      expect(
        controller
            .aiChatForDocument(document.id)!
            .messages
            .last
            .needsFullDocument,
        isTrue,
      );
      // A newer question fails; its retry must not inherit the
      // escalation the older answer asked for.
      await controller.startAiChatQuestion(
        document: document,
        config: config,
        localeTag: 'pt-BR',
        question: 'pergunta dois',
        excerpt: 'Ele arrancou a folha de abril.',
        client: client,
      );
      await idle(tester, controller, document.id);

      await tester.pumpWidget(
        app(
          DocumentAiChatSheet(
            controller: controller,
            documentId: document.id,
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tentar de novo'));
      await idle(tester, controller, document.id);
      await tester.pumpAndSettle();
      expect(prompts.last, contains('Passage and its surroundings'));
      expect(prompts.last, isNot(contains('The full document is provided')));
      expect(
        controller.aiChatForDocument(document.id)!.messages.last.text,
        'Resposta dois.',
      );
      controller.dispose();
    });

    testWidgets('botão de documento completo some quando não cabe', (
      tester,
    ) async {
      final controller = await seededController();
      // runAsync: persisting a document this size yields on a
      // zero timer, which fake-async never fires while the test
      // body itself is awaiting the write.
      final document = (await tester.runAsync(
        () => controller.createDocument(
          title: 'Episódio',
          content:
              '${'longe ' * 6000}\n\nEle arrancou a folha de abril.\n\n'
              '${'longe ' * 6000}',
        ),
      ))!;
      final config = await controller.aiSummaryConfig.load();
      final prompts = <String>[];
      final client = fakeClient(
        prompts,
        (_) => 'Não encontrei no trecho. [[NEEDS_FULL_DOCUMENT]]',
      );
      await controller.startAiChatQuestion(
        document: document,
        config: config,
        localeTag: 'pt-BR',
        question: 'pq ele arranca',
        excerpt: 'Ele arrancou a folha de abril.',
        client: client,
      );
      await idle(tester, controller, document.id);
      await tester.pumpWidget(
        app(
          DocumentAiChatSheet(
            controller: controller,
            documentId: document.id,
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enviar documento completo'), findsOneWidget);
      // The hint no longer claims only the passage was received.
      expect(find.textContaining('só o trecho'), findsNothing);

      // The document grows past any budget: the saved request must
      // not keep offering a send that can never fit.
      await tester.runAsync(
        () =>
            controller.updateDocument(document.copyWith(content: 'x' * 700000)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enviar documento completo'), findsNothing);
      controller.dispose();
    });
  });
}
