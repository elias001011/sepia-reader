import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/document_summary.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/screens/document_ai_chat_sheet.dart';
import 'package:sepia_reader/screens/library_screen.dart';
import 'package:sepia_reader/screens/summary_batch_sheet.dart';
import 'package:sepia_reader/services/ai/ai_config.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/summary_generation_manager.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/widgets/summary_batch_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

Widget app(Widget home) => MaterialApp(
  locale: const Locale('pt'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: home),
);

const geminiConfig = AiSummaryConfig(
  mode: AiSummaryMode.gemini,
  geminiApiKey: 'chave-de-teste',
  geminiConsentVersion: currentGeminiConsentVersion,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('folha truncada desligando stale não crasha nem promete '
      'Gemini com IA desligada', (tester) async {
    // 201 summarized documents bust the classification hash budget,
    // so the plan is truncated; a few new ones give the toggle
    // something to generate.
    final now = DateTime.utc(2026, 12, 20);
    LibraryDocument doc(String id) => LibraryDocument(
      id: id,
      title: 'Doc $id',
      content: 'Texto $id',
      extension: 'md',
      createdAt: now,
      updatedAt: now,
    );
    SharedPreferences.setMockInitialValues({
      'sepia.summaries.v1': jsonEncode([
        for (var i = 0; i < 201; i++)
          DocumentSummary(
            documentId: 'old$i',
            text: 'Resumo',
            locale: 'pt-BR',
            provider: 'gemini',
            model: 'm',
            sourceHash: 'velho',
            createdAt: now,
            updatedAt: now,
          ).toJson(),
      ]),
    });
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await tester.pumpWidget(
      app(
        SummaryBatchSheet(
          controller: controller,
          documents: [
            for (var i = 0; i < 201; i++) doc('old$i'),
            doc('novo1'),
            doc('novo2'),
          ],
        ),
      ),
    );
    await tester.pump();
    final toggle = find.byType(Switch);
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // AI is off: the sheet says so instead of quoting Gemini calls.
    expect(find.textContaining('IA de resumo está desligada'), findsOneWidget);
    expect(find.textContaining('Gemini: cerca de'), findsNothing);
    controller.dispose();
  });

  testWidgets('botão de contexto some da resposta antiga', (tester) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.aiSummaryConfig.save(geminiConfig);
    final document = await controller.createDocument(
      title: 'Livro',
      content: 'Ela voltou anos depois.',
    );
    var asks = 0;
    final client = GeminiSummaryClient(
      client: MockClient((_) async {
        asks++;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {
                      'text': asks == 1
                          ? 'Não sei, isso não está neste documento.\n'
                                '[[NEEDS_CONTEXT]]'
                          : 'Ela é a Ana.',
                    },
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
    await tester.runAsync(() async {
      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'Quem é ela?',
        client: client,
      );
      while (controller.aiChatGeneration.isRunning(document.id)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await controller.startAiChatQuestion(
        document: document,
        config: geminiConfig,
        localeTag: 'pt-BR',
        question: 'E depois?',
        client: client,
      );
      while (controller.aiChatGeneration.isRunning(document.id)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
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
    // The needs-context answer is no longer the latest: its button
    // would re-ask the newer question, so it is gone.
    expect(find.text('Enviar contexto adicional'), findsNothing);
    controller.dispose();
  });

  testWidgets('re-toque na ordenação inverte a direção', (tester) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await tester.pumpWidget(app(LibraryScreen(controller: controller)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ordenar biblioteca'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nome'));
    await tester.pumpAndSettle();
    expect(controller.settings.librarySort, 'name');
    final firstDirection = controller.settings.librarySortAscending;
    await tester.tap(find.text('Nome'));
    await tester.pumpAndSettle();
    expect(controller.settings.librarySortAscending, !firstDirection);
    controller.dispose();
  });

  testWidgets('card do lote cabe em viewport baixo', (tester) async {
    tester.view.physicalSize = const Size(400, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final gate = Completer<bool>();
    controller.summaryGeneration.startBatch([
      for (var i = 0; i < 5; i++)
        SummaryBatchEntry.generate(
          documentId: 'doc$i',
          title: 'Documento com título bem longo número $i',
          run: (token, onProgress, onPhase) => gate.future,
        ),
    ], parallelLimit: 2);
    await tester.pumpWidget(
      app(
        Align(
          alignment: Alignment.bottomCenter,
          child: SummaryBatchCard(controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final card = tester.getSize(
      find.byKey(const ValueKey('summary-batch-card')),
    );
    expect(card.height, lessThanOrEqualTo(300 * 0.6 + 1));
    gate.complete(true);
    controller.dispose();
  });

  testWidgets('preview do card não corta meia linha', (tester) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.createDocument(
      title: 'Um título bem longo que ocupa duas linhas inteiras do card',
      content: List.filled(60, 'palavra').join(' '),
    );
    await tester.pumpWidget(app(LibraryScreen(controller: controller)));
    await tester.pumpAndSettle();
    final preview = tester.widget<Text>(find.textContaining('palavra palavra'));
    // The fixed-height card squeezed by a two-line title leaves
    // room for two preview lines, not three clipped in half.
    expect(preview.maxLines, lessThanOrEqualTo(2));
    controller.dispose();
  });
}
