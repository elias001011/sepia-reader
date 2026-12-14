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

    // A second answer generating: the context button must be disabled,
    // not a tap that silently does nothing after the picker.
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
      question: 'Tem certeza?',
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
}
