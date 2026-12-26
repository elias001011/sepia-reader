import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/screens/editor_screen.dart';
import 'package:sepia_reader/services/storage_service.dart';
import 'package:sepia_reader/state/app_controller.dart';

import 'support/offline_updates.dart';

class _TestStorage extends StorageService {
  bool failWrites = false;
  int writes = 0;

  @override
  Future<void> saveDocument(
    List<LibraryDocument> documents,
    LibraryDocument changed,
  ) async {
    writes++;
    if (failWrites) throw StateError('test write failure');
    await super.saveDocument(documents, changed);
  }
}

/// The document title used to be a live [TextField] in the editor's AppBar,
/// which made it the first focusable node of the route: whenever a modal
/// sheet on top of the editor closed, focus restoration landed there, the
/// title got selected and the soft keyboard came up as if a rename had been
/// asked for. It is a plain label now, so there is nothing to land on —
/// these tests pin both halves of that: no editable title by default, and
/// still an editable one when the user actually taps it.
void main() {
  Future<void> openEditor(
    WidgetTester tester, {
    StorageService? storage,
  }) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'sepia.settings.v1': jsonEncode(
        const AppSettings(localeCode: 'pt_BR').toJson(),
      ),
    });
    final controller = AppController(
      storage: storage,
      updateChecker: offlineUpdateChecker(),
    );
    await controller.initialize();
    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
  }

  Finder appBarTitle() => find.descendant(
    of: find.byType(AppBar),
    matching: find.text('Bem-vindo ao Sépia'),
  );

  Finder appBarEditable() => find.descendant(
    of: find.byType(AppBar),
    matching: find.byType(EditableText),
  );

  testWidgets('o título é um rótulo, não um campo sempre editável', (
    tester,
  ) async {
    await openEditor(tester);
    expect(appBarTitle(), findsOneWidget);
    expect(appBarEditable(), findsNothing);
  });

  testWidgets('fechar os ajustes de leitura não abre o teclado no título', (
    tester,
  ) async {
    await openEditor(tester);

    await tester.tap(find.byTooltip('Ajustes de leitura'));
    await tester.pumpAndSettle();
    final apply = find.widgetWithText(FilledButton, 'Aplicar na leitura');
    expect(apply, findsOneWidget, reason: 'the reading settings sheet opened');
    await tester.dragUntilVisible(
      apply,
      find.byType(SingleChildScrollView).last,
      const Offset(0, -120),
    );
    await tester.pumpAndSettle();
    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(apply, findsNothing, reason: 'the sheet must close after applying');
    expect(
      appBarEditable(),
      findsNothing,
      reason: 'closing a sheet must not turn the title into a live field',
    );
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('tocar no título ainda permite renomear', (tester) async {
    await openEditor(tester);
    await tester.tap(appBarTitle());
    await tester.pumpAndSettle();
    expect(appBarEditable(), findsOneWidget);
    await tester.enterText(appBarEditable(), 'Minha fic');
    await tester.pump(const Duration(milliseconds: 900));
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Minha fic'),
      ),
      findsOneWidget,
    );
  });

  Finder editorField() => find.descendant(
    of: find.byType(EditorScreen),
    matching: find.byType(TextField),
  );

  bool editorHasFocus(WidgetTester tester) =>
      tester.widget<TextField>(editorField()).focusNode!.hasFocus;

  Offset editorTextPoint(WidgetTester tester) =>
      tester.getRect(editorField()).topLeft + const Offset(70, 42);

  testWidgets('abrir o editor não foca nem abre o teclado', (tester) async {
    await openEditor(tester);
    expect(editorHasFocus(tester), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('selecionar texto não foca nem abre o teclado', (tester) async {
    await openEditor(tester);
    await tester.longPressAt(editorTextPoint(tester));
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(editorField()).controller!;
    expect(
      controller.selection.isCollapsed,
      isFalse,
      reason: 'the long-press really selected text',
    );
    expect(editorHasFocus(tester), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(
      find.byType(AdaptiveTextSelectionToolbar),
      findsOneWidget,
      reason: 'selection actions stay available without the keyboard',
    );
  });

  testWidgets('toque duplo pra selecionar não mantém o teclado', (
    tester,
  ) async {
    await openEditor(tester);
    final point = editorTextPoint(tester);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(editorField()).controller!;
    expect(controller.selection.isCollapsed, isFalse);
    expect(editorHasFocus(tester), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('toque triplo pra selecionar não mantém o teclado', (
    tester,
  ) async {
    await openEditor(tester);
    final point = editorTextPoint(tester);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(editorField()).controller!;
    expect(controller.selection.isCollapsed, isFalse);
    expect(editorHasFocus(tester), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('desktop: selecionar mantém foco pra digitar por cima', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await openEditor(tester);
    final point = editorTextPoint(tester);
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(editorField()).controller!;
    expect(controller.selection.isCollapsed, isFalse);
    // No soft keyboard on desktop: selection keeps focus so typing
    // replaces the selected word, as before the guard.
    expect(editorHasFocus(tester), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('tocar pra editar foca e abre o teclado', (tester) async {
    await openEditor(tester);
    await tester.tapAt(editorTextPoint(tester));
    await tester.pumpAndSettle();
    expect(editorHasFocus(tester), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('um documento ausente abre uma tela recuperável', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: EditorScreen(controller: controller, documentId: 'ausente'),
      ),
    );
    final missing = AppLocalizations.of(tester.element(find.byType(Scaffold)))
        .documentNotFound;
    expect(find.text(missing), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mover o cursor não salva e uma falha preserva o rascunho', (
    tester,
  ) async {
    final storage = _TestStorage();
    await openEditor(tester, storage: storage);
    final field = find.byType(TextField);
    final controller = tester.widget<TextField>(field).controller!;
    controller.selection = const TextSelection.collapsed(offset: 2);
    await tester.pump(const Duration(milliseconds: 800));
    expect(storage.writes, 0);

    storage.failWrites = true;
    await tester.enterText(field, 'Texto ainda no editor');
    await tester.pump();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsOneWidget);
    expect(controller.text, 'Texto ainda no editor');
    expect(find.byType(SnackBar), findsOneWidget);

    storage.failWrites = false;
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsNothing);
    final documents = await storage.loadLocalDocuments();
    expect(documents.single.content, 'Texto ainda no editor');
  });
}
