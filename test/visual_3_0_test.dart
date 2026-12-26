import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/theme/sepia_motion.dart';
import 'package:sepia_reader/widgets/document_search_bar.dart';
import 'package:sepia_reader/widgets/top_bar.dart';

import 'support/offline_updates.dart';

void main() {
  Future<AppController> pumpLibrary(
    WidgetTester tester, {
    Size size = const Size(900, 1100),
    bool reducedMotion = false,
    String content = '# Hi\n\nSome text to read and edit.',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'sepia.settings.v1': jsonEncode(
        const AppSettings(localeCode: 'en').toJson(),
      ),
    });
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.createDocument(title: 'Doc', content: content);
    await tester.pumpWidget(
      reducedMotion
          ? MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: SepiaApp(controller: controller),
            )
          : SepiaApp(controller: controller),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> openDocument(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Doc.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Doc.md'));
    await tester.pumpAndSettle();
  }

  testWidgets('biblioteca flutuante, editor seco e compacto', (tester) async {
    await pumpLibrary(tester);

    expect(find.byType(SepiaTopBar), findsOneWidget);
    final libraryBar = find.byKey(const ValueKey('library-toolbar'));
    expect(tester.getSize(libraryBar).height, SepiaTopBar.height);
    final shape =
        tester.widget<Material>(libraryBar).shape as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.circular(18));

    await openDocument(tester);

    // The editor dropped the floating card (Elias's feedback): a dry
    // 52 px surface bar, no SepiaTopBar anywhere in it.
    expect(find.byType(SepiaTopBar), findsNothing);
    final editorBar = find.byKey(const ValueKey('editor-toolbar'));
    expect(tester.getSize(editorBar).height, 52);
    expect(
      find.descendant(of: editorBar, matching: find.text('Doc')),
      findsOneWidget,
    );

    // Search occupies the same dry bar instead of a third shape.
    await tester.tap(
      find.descendant(
        of: editorBar,
        matching: find.byIcon(Icons.search_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: editorBar, matching: find.byType(DocumentSearchBar)),
      findsOneWidget,
    );
    expect(find.text('Doc'), findsNothing);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(DocumentSearchBar), findsNothing);
    expect(
      find.descendant(of: editorBar, matching: find.text('Doc')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion zera as durações de movimento', (tester) async {
    late Duration standard;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Builder(
          builder: (context) {
            standard = context.motionDuration(SepiaMotion.standard);
            return const Scaffold(
              body: Column(
                children: [
                  SepiaTopBar(child: Text('bar')),
                  SepiaSwitcher(child: Text('state', key: ValueKey('state'))),
                  SepiaContentFade(changeKey: 'a', child: Text('content')),
                ],
              ),
            );
          },
        ),
      ),
    );

    expect(standard, Duration.zero);
    expect(
      tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration,
      Duration.zero,
    );
    expect(
      tester
          .widget<TweenAnimationBuilder<double>>(
            find.byWidgetPredicate((w) => w is TweenAnimationBuilder<double>),
          )
          .duration,
      Duration.zero,
    );

    // A content-key change lands at full opacity in the same frame.
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(
          body: SepiaContentFade(changeKey: 'b', child: Text('content')),
        ),
      ),
    );
    await tester.pump();
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('transições não quebram a navegação editor/leitura/biblioteca', (
    tester,
  ) async {
    await pumpLibrary(tester);
    await openDocument(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Reading mode'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Exit reading mode'), findsOneWidget);
    expect(find.text('Some text to read and edit.'), findsOneWidget);

    await tester.tap(find.byTooltip('Exit reading mode'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-toolbar')), findsOneWidget);

    await tester.tap(find.byTooltip('Back to library'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-toolbar')), findsOneWidget);
    expect(find.text('Doc.md'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editar/preview no mobile alterna sem perder o texto', (
    tester,
  ) async {
    await pumpLibrary(tester, size: const Size(390, 844));
    await openDocument(tester);

    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Some text to read and edit.'), findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller!.text, contains('Some text to read and edit.'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion abre o documento sem esperar animação', (
    tester,
  ) async {
    await pumpLibrary(tester, reducedMotion: true);
    await tester.ensureVisible(find.text('Doc.md'));
    await tester.pump();
    await tester.tap(find.text('Doc.md'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('editor-toolbar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Elias's feedback on the floating stack: the editor header is
  // dry and compact again — plain rows on the surface, hairlines
  // between them, no card anywhere — while the library above keeps
  // its floating bar.
  testWidgets('editor mobile 390px: cabeçalho seco e compacto', (tester) async {
    await pumpLibrary(tester, size: const Size(390, 844));
    await openDocument(tester);

    final topBar = find.byKey(const ValueKey('editor-toolbar'));
    final chrome = find.byKey(const ValueKey('editor-chrome'));
    final status = find.byKey(const ValueKey('editor-status-bar'));
    expect(topBar, findsOneWidget);
    expect(chrome, findsOneWidget);
    expect(status, findsOneWidget);
    expect(find.byType(SepiaTopBar), findsNothing);
    expect(find.byKey(const ValueKey('editor-chrome-card')), findsNothing);
    expect(find.byKey(const ValueKey('editor-status-card')), findsNothing);

    // Compact: bar + toolbar row + tabs row fit in 150 px at 390 px
    // wide (the floating stack took ~185), and the chrome spans the
    // full width instead of floating inside margins.
    final headerHeight =
        tester.getBottomLeft(chrome).dy - tester.getTopLeft(topBar).dy;
    expect(headerHeight, lessThanOrEqualTo(150));
    expect(tester.getSize(chrome).width, 390);
    expect(tester.getSize(status).width, 390);

    // Toolbar tools and the edit/preview tabs are rows of the dry
    // chrome; the counters live in the status strip.
    expect(
      find.descendant(of: chrome, matching: find.byTooltip('Bold')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chrome, matching: find.byType(SegmentedButton<bool>)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: status, matching: find.text('.md')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull, reason: 'no overflow at 390px');

    // Typing keeps focus and text; preview drops the toolbar row
    // and coming back restores both.
    final field = find.byType(TextField).last;
    await tester.tap(field);
    await tester.enterText(field, 'Hello integrated editor');
    await tester.pump(const Duration(seconds: 1));
    var textField = tester.widget<TextField>(field);
    expect(textField.focusNode!.hasFocus, isTrue);
    expect(textField.controller!.text, 'Hello integrated editor');

    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Hello integrated editor'), findsOneWidget);
    expect(find.byTooltip('Bold'), findsNothing);
    expect(chrome, findsOneWidget, reason: 'tabs row keeps the chrome');

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    textField = tester.widget<TextField>(find.byType(TextField).last);
    expect(textField.controller!.text, 'Hello integrated editor');
    await tester.tap(find.byType(TextField).last);
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).focusNode!.hasFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('editor largo: seções no chrome seco, cabeçalhos discretos', (
    tester,
  ) async {
    final filler = 'word ' * 2500;
    await pumpLibrary(
      tester,
      size: const Size(1200, 900),
      content: '# One\n\n$filler\n\n# Two\n\n$filler',
    );
    await openDocument(tester);

    final chrome = find.byKey(const ValueKey('editor-chrome'));
    final status = find.byKey(const ValueKey('editor-status-bar'));
    expect(chrome, findsOneWidget);
    expect(status, findsOneWidget);
    expect(find.byType(SepiaTopBar), findsNothing);
    // Dry chrome spans the full width, no floating margins.
    expect(tester.getSize(chrome).width, 1200);
    expect(tester.getSize(status).width, 1200);

    // The section row joined the formatting tools in the same dry
    // chrome; there are no mobile tabs in the wide layout.
    expect(
      find.descendant(of: chrome, matching: find.text('1/2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chrome, matching: find.byTooltip('Bold')),
      findsOneWidget,
    );
    expect(find.byType(SegmentedButton<bool>), findsNothing);

    // Pane headers are quiet labels, outside the chrome.
    for (final label in ['EDITOR', 'READING']) {
      final header = find.text(label);
      expect(header, findsOneWidget);
      expect(find.ancestor(of: header, matching: chrome), findsNothing);
      final style = tester.widget<Text>(header).style!;
      expect(
        style.color,
        Theme.of(tester.element(header)).colorScheme.onSurfaceVariant,
      );
    }

    // Moving to the next section still works from the chrome.
    await tester.tap(
      find.descendant(
        of: chrome,
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: chrome, matching: find.text('2/2')),
      findsOneWidget,
    );
    final textField = tester.widget<TextField>(find.byType(TextField).last);
    expect(textField.controller!.text, contains('# Two'));
    expect(tester.takeException(), isNull);
  });
}
