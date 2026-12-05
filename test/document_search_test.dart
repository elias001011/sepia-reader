import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/screens/editor_screen.dart';
import 'package:sepia_reader/services/document_search.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/widgets/document_search_bar.dart';
import 'package:sepia_reader/widgets/markdown_search_highlight.dart';
import 'package:sepia_reader/widgets/markdown_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

final _findField = find.byKey(const ValueKey('document-search'));
Finder _count(String text) => find.descendant(
  of: find.byType(DocumentSearchBar),
  matching: find.text(text),
);

final _editorField = find.byWidgetPredicate(
  (widget) => widget is TextField && widget.expands,
);

Future<void> _control(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(_findField, query);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

Future<AppController> _open(
  WidgetTester tester,
  String content, {
  String extension = 'md',
  double width = 1080,
  bool autoHide = false,
  bool tts = false,
}) async {
  tester.view.physicalSize = Size(width, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({
    'sepia.settings.v1': jsonEncode(
      AppSettings(
        localeCode: 'en',
        autoHideReaderControls: autoHide,
        ttsEnabled: tts,
      ).toJson(),
    ),
  });
  final controller = AppController(updateChecker: offlineUpdateChecker());
  await controller.initialize();
  await controller.createDocument(
    title: 'Find fixture',
    extension: extension,
    content: content,
  );
  await tester.pumpWidget(SepiaApp(controller: controller));
  await tester.pumpAndSettle();
  await _control(tester, LogicalKeyboardKey.keyF);
  expect(
    tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
    isTrue,
  );
  final card = find.text('Find fixture.$extension');
  await tester.ensureVisible(card);
  await tester.tap(card);
  await tester.pumpAndSettle();
  expect(find.byType(EditorScreen), findsOneWidget);
  return controller;
}

void main() {
  test('rendered search matches across formatting and skips link definitions', () async {
    const content =
        '# Olá\n\nUm **trecho** visível e [outro][ref].\n\n[ref]: https://secret.example';
    final matches = await findInDocument(
      query: 'UM trecho visível',
      content: content,
      source: false,
      markdown: true,
    );
    expect(matches.single.chunk, 1);
    expect(
      await findInDocument(
        query: 'secret.example',
        content: content,
        source: false,
        markdown: true,
      ),
      isEmpty,
    );
    expect(
      await findInDocument(
        query: 'secret.example',
        content: content,
        source: true,
        markdown: true,
      ),
      hasLength(1),
    );
  });

  testWidgets('Ctrl+F searches the full editor draft and navigates chapters', (
    tester,
  ) async {
    final content =
        '# First\n\n${'word ' * 4200}\n\n# Later\n\nTarget first. Target second.';
    final controller = await _open(tester, content);
    await tester.tap(_editorField);
    await tester.pump();
    await _control(tester, LogicalKeyboardKey.keyF);
    final controllerBefore = tester.widget<TextField>(_editorField).controller!;
    expect(controllerBefore.text, startsWith('# First'));
    await _search(tester, 'target');
    expect(_count('1/2'), findsOneWidget);
    expect(controllerBefore.text, startsWith('# Later'));
    expect(
      controllerBefore.selection.textInside(controllerBefore.text),
      'Target',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_count('2/2'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(_count('1/2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_findField, findsNothing);
    expect(
      controller.documents
          .firstWhere((doc) => doc.title == 'Find fixture')
          .content,
      content,
    );
  });

  testWidgets('preview searches the rendered HTML and reuses the search bar', (
    tester,
  ) async {
    await _open(
      tester,
      '<p>One <strong>target</strong> here.</p>',
      extension: 'html',
    );
    await tester.tap(find.byTooltip('Find in document'));
    await tester.pumpAndSettle();
    await _search(tester, 'one target here');
    expect(_count('1/1'), findsOneWidget);
    final document = tester.widget<DocumentView>(find.byType(DocumentView));
    expect(document.searchMatch?.chunk, 0);
    expect(document.document.extension, 'md');
    expect(_markdownMatchBox(tester), isNotNull);
    await tester.tap(find.byTooltip('Find in document'));
    await tester.pumpAndSettle();
    expect(_findField, findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  for (final content in [
    'Antes target depois.',
    '~~~\ntarget\n~~~',
    r'$$ target $$',
  ]) {
    testWidgets('plain Markdown highlight: $content', (tester) async {
      await _open(tester, content);
      await _control(tester, LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Find in document (Ctrl+F)'));
      await tester.pumpAndSettle();
      await _search(tester, 'target');
      expect(_count('1/1'), findsOneWidget);
      expect(_markdownMatchBox(tester), isNotNull);
    });
  }

  testWidgets('reader highlights only the selected Markdown occurrence', (
    tester,
  ) async {
    await _open(
      tester,
      'Before **target** comes a long stretch of ordinary words and _target_ at the end.',
    );
    await _control(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find in document (Ctrl+F)'));
    await tester.pumpAndSettle();
    await _search(tester, 'target');
    expect(_count('1/2'), findsOneWidget);
    final first = _markdownMatchBox(tester)!;
    expect(first, _renderedWordBox(tester, 'target', last: false));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_count('2/2'), findsOneWidget);
    final second = _markdownMatchBox(tester)!;
    expect(second, _renderedWordBox(tester, 'target', last: true));
    expect(second, isNot(first));

    await tester.tapAt(const Offset(410, 570));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(_count('2/2'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownSearchHighlight), findsNothing);
    expect(_findField, findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('reader reveals Markdown code matches on both ends of a line', (
    tester,
  ) async {
    await _open(tester, '~~~text\ntarget ${'x' * 160} target\n~~~', width: 320);
    await _control(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find in document (Ctrl+F)'));
    await tester.pumpAndSettle();
    await _search(tester, 'target');

    final scrollable = find.descendant(
      of: find.byType(MarkdownSearchHighlight),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.right,
      ),
    );
    ScrollPosition horizontalScroll() =>
        tester.state<ScrollableState>(scrollable).position;

    expect(_count('1/2'), findsOneWidget);
    final firstWidth = _markdownMatchBox(tester)!.width;
    expect(horizontalScroll().pixels, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_count('2/2'), findsOneWidget);
    final lastOffset = horizontalScroll().pixels;
    expect(lastOffset, greaterThan(0));
    expect(_markdownMatchBox(tester)!.width, closeTo(firstWidth, .1));
    final highlight = tester.renderObject(find.byType(MarkdownSearchHighlight));
    expect(highlight.debugNeedsPaint, isFalse);
    horizontalScroll().jumpTo(lastOffset - 10);
    expect(highlight.debugNeedsPaint, isTrue);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_count('1/2'), findsOneWidget);
    expect(horizontalScroll().pixels, lessThan(lastOffset));
    expect(_markdownMatchBox(tester)!.width, closeTo(firstWidth, .1));
  });

  testWidgets(
    'reader finds code lines beyond the viewport and keeps the island visible',
    (tester) async {
      final content = [
        for (var i = 0; i < 180; i++)
          'final input$i = ${i == 160 ? 'selectedItem' : '0'};',
      ].join('\n');
      await _open(
        tester,
        content,
        extension: 'dart',
        width: 320,
        autoHide: true,
        tts: true,
      );
      await _control(tester, LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byTooltip('Find in document (Ctrl+F)'));
      await tester.pumpAndSettle();
      await _search(tester, 'selectedItem');
      expect(_count('1/1'), findsOneWidget);
      final code = tester.widget<CodeViewer>(find.byType(CodeViewer));
      expect(code.searchMatch?.chunk, 1);
      expect(code.searchMatch?.line, 40);
      final row = code.searchLineKey!.currentContext!;
      final highlighted = <String>[];
      final richText = find.descendant(
        of: find.byKey(code.searchLineKey!),
        matching: find.byType(RichText),
      );
      for (final widget in tester.widgetList<RichText>(richText)) {
        widget.text.visitChildren((span) {
          if (span is TextSpan && span.style?.backgroundColor != null) {
            highlighted.add(span.text ?? '');
          }
          return true;
        });
      }
      expect(highlighted.join(), 'selectedItem');
      expect(
        (row.findRenderObject()! as RenderBox).localToGlobal(Offset.zero).dy,
        inInclusiveRange(55, 700),
      );
      await tester.pump(const Duration(seconds: 5));
      final controls = find.byKey(const ValueKey('reader-controls'));
      expect(tester.widget<AnimatedOpacity>(controls).opacity, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_findField, findsNothing);
      expect(find.byType(CodeViewer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('deleting the last bookmark updates the open sheet', (
    tester,
  ) async {
    final controller = await _open(tester, '# Title\n\nA paragraph.');
    final document = controller.documents.firstWhere(
      (doc) => doc.title == 'Find fixture',
    );
    await controller.addBookmark(
      document.id,
      chunkIndex: 0,
      excerpt: 'Saved passage',
    );
    await _control(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bookmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Saved passage'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove bookmark'));
    await tester.pumpAndSettle();
    expect(find.text('Saved passage'), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(controller.bookmarksForDocument(document.id), isEmpty);
  });
}

Rect? _markdownMatchBox(WidgetTester tester) =>
    MarkdownSearchHighlight.firstBox(
      tester.renderObject(find.byType(MarkdownSearchHighlight)),
    );

Rect _renderedWordBox(WidgetTester tester, String word, {required bool last}) {
  final highlight = find.byType(MarkdownSearchHighlight);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: highlight, matching: find.byType(RichText)).first,
  );
  final text = paragraph.text.toPlainText();
  final start = last ? text.lastIndexOf(word) : text.indexOf(word);
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + word.length),
      )
      .single;
  return MatrixUtils.transformRect(
    paragraph.getTransformTo(tester.renderObject(highlight)),
    box.toRect(),
  );
}
