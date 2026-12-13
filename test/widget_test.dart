import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/state/app_controller.dart';

import 'support/offline_updates.dart';

void main() {
  testWidgets('exibe a biblioteca e o documento inicial', (tester) async {
    _useLocale('pt_BR');
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pump();

    expect(find.text('Sépia'), findsOneWidget);
    expect(find.text('Biblioteca'), findsOneWidget);
    expect(find.text('Bem-vindo ao Sépia.md'), findsOneWidget);
  });

  testWidgets('biblioteca se adapta a uma tela mobile', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _useLocale('pt_BR');
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pump();

    expect(find.text('Sua biblioteca, no seu ritmo.'), findsOneWidget);
    expect(find.text('Novo'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Modo leitura',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Modo leitura'), findsNothing);
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Modo leitura',
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton && widget.tooltip == 'Voltar à biblioteca',
        ),
      ),
      const Size(36, 36),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('reader-controls')),
          )
          .opacity,
      1,
    );
    final mobileException = tester.takeException();
    expect(
      mobileException,
      isNull,
      reason: mobileException is FlutterError
          ? mobileException.toStringDeep()
          : '$mobileException',
    );
  });

  testWidgets('oculta controles de leitura e os revela ao tocar no topo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _useLocale('pt_BR', autoHideReaderControls: true);
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Modo leitura',
      ),
    );
    await tester.pump();
    final controls = find.byKey(const ValueKey('reader-controls'));
    await tester.pump(const Duration(seconds: 3));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 0);

    await tester.tapAt(const Offset(195, 20));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 1);
  });

  testWidgets(
    'marcadores ficam visíveis no compacto e a barra não some com a folha aberta',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      _useLocale('pt_BR', autoHideReaderControls: true);
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();

      await tester.pumpWidget(SepiaApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Bem-vindo ao Sépia.md'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bem-vindo ao Sépia.md'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton && widget.tooltip == 'Modo leitura',
        ),
      );
      await tester.pump();

      Finder button(String tooltip) => find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == tooltip,
      );
      // Bookmarks never fold into the overflow sheet.
      expect(button('Marcar esta posição'), findsOneWidget);
      expect(button('Marcadores'), findsOneWidget);
      expect(button('Ajustes'), findsOneWidget); // the overflow button

      await tester.tap(button('Ajustes'));
      await tester.pumpAndSettle();
      // Well past the 4s auto-hide: with the sheet open the bar stays.
      await tester.pump(const Duration(seconds: 6));
      final controls = find.byKey(const ValueKey('reader-controls'));
      expect(tester.widget<AnimatedOpacity>(controls).opacity, 1);
    },
  );

  testWidgets('exibe a interface e o documento inicial em inglês', (
    tester,
  ) async {
    _useLocale('en');
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pump();

    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Welcome to Sépia.md'), findsOneWidget);
    expect(find.text('Your library, at your pace.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desfaz e refaz mudanças durante a sessão do editor', (
    tester,
  ) async {
    _useLocale('pt_BR');
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pump();
    await tester.ensureVisible(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bem-vindo ao Sépia.md'));
    await tester.pumpAndSettle();

    final editorFinder = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.expands,
    );
    final initialText = tester.widget<TextField>(editorFinder).controller!.text;
    await tester.tap(editorFinder);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(editorFinder, 'texto novo');
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(
      find.byTooltip('Desfazer · histórico desta sessão'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(
      tester.widget<TextField>(editorFinder).controller!.text,
      initialText,
    );

    await tester.tap(
      find.byTooltip('Refazer · histórico desta sessão'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(
      tester.widget<TextField>(editorFinder).controller!.text,
      'texto novo',
    );
    await tester.pump(const Duration(milliseconds: 800));
  });

  testWidgets('cria e abre uma pasta na biblioteca', (tester) async {
    _useLocale('pt_BR');
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.createFolder(name: 'Ficções');

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Ficções'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ficções'));
    await tester.pumpAndSettle();

    expect(find.text('Raiz da biblioteca'), findsOneWidget);
    expect(find.text('Sua próxima leitura começa aqui'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renomeia um arquivo pelo menu do cartão', (tester) async {
    _useLocale('pt_BR');
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();
    final card = find.ancestor(
      of: find.text('Bem-vindo ao Sépia.md'),
      matching: find.byType(Card),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: card, matching: find.byTooltip('Mostrar menu')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Renomear'));
    await tester.pumpAndSettle();

    final nameField = find.byType(TextField).last;
    await tester.enterText(nameField, 'Minha fic');
    await tester.tap(find.widgetWithText(FilledButton, 'Renomear'));
    await tester.pumpAndSettle();

    expect(find.text('Minha fic.md'), findsOneWidget);
    expect(controller.documents.single.title, 'Minha fic');
    expect(controller.documents.single.extension, 'md');
  });
}

void _useLocale(String localeCode, {bool autoHideReaderControls = false}) {
  SharedPreferences.setMockInitialValues({
    'sepia.settings.v1': jsonEncode(
      AppSettings(
        localeCode: localeCode,
        autoHideReaderControls: autoHideReaderControls,
      ).toJson(),
    ),
  });
}
