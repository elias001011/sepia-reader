import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/screens/document_summary_sheet.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/widgets/sheet_scaffold.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<AppController> pumpSheet(WidgetTester tester) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final document = await controller.createDocument(
      title: 'Livro',
      content: 'Um texto qualquer.',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppSheet(
                context: context,
                builder: (_) => DocumentSummarySheet(
                  controller: controller,
                  documentId: document.id,
                ),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('sem resumo e com IA desligada, oferece configurar', (
    tester,
  ) async {
    await pumpSheet(tester);
    expect(find.text('Este documento ainda não tem resumo.'), findsOneWidget);
    expect(find.text('Configurar IA'), findsOneWidget);
    expect(find.text('Gerar resumo'), findsNothing);
  });

  testWidgets('resumo salvo aparece na mesma janela', (tester) async {
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    final document = await controller.createDocument(
      title: 'Livro',
      content: 'Um texto qualquer.',
    );
    await controller.saveDocumentSummary(
      document: document,
      text: 'O resumo guardado.',
      locale: 'pt-BR',
      provider: 'gemini',
      model: 'gemini-3.5-flash-lite',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: DocumentSummarySheet(
            controller: controller,
            documentId: document.id,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('O resumo guardado.'), findsOneWidget);
    // AI is off in this test, so regenerating offers configuration
    // instead of failing with a not-configured error.
    expect(find.text('Configurar IA'), findsOneWidget);
    expect(find.text('Apagar resumo'), findsOneWidget);
  });
}
