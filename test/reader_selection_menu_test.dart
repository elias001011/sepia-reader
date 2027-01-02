import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/theme/sepia_theme.dart';
import 'package:sepia_reader/widgets/markdown_view.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + .05) / (math.min(la, lb) + .05);
}

/// Selecting text in reading mode washed the whole screen out (pale default
/// highlight over cream-on-brown paper) and inflated the menu buttons by
/// inheriting the interface scale twice. Both stay fixed at 390 px even
/// with the interface scale turned all the way up.
void main() {
  testWidgets('selection menu normal sized, highlight keeps contrast', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const settings = AppSettings(localeCode: 'pt_BR', uiScale: 1.6);
    final now = DateTime(2026);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt', 'BR'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        themeMode: ThemeMode.light,
        theme: buildSepiaTheme(settings, Brightness.light),
        darkTheme: buildSepiaTheme(settings, Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: DocumentView(
            document: LibraryDocument(
              id: 'x',
              title: 'EP',
              content:
                  'O Elias olhou a camiseta. Era verdade. Tinha dormido, '
                  'tomado café e saído do hotel sem casaco.\n\n'
                  '— Me devolve.\n\n— Agora ele tá com o meu cheiro.',
              extension: 'md',
              createdAt: now,
              updatedAt: now,
            ),
            settings: settings,
            onAskAiAboutSelection: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The highlight is chosen against the paper and keeps the cream text
    // readable, unlike the pale theme default.
    final selectionTheme = tester.widget<TextSelectionTheme>(
      find.byType(TextSelectionTheme).first,
    );
    final highlight = Color.alphaBlend(
      selectionTheme.data.selectionColor!,
      settings.readerBackground,
    );
    expect(_contrast(highlight, settings.readerText), greaterThan(4));
    expect(_contrast(highlight, settings.readerBackground), greaterThan(1.5));

    await tester.longPress(find.textContaining('camiseta').first);
    await tester.pumpAndSettle();
    expect(find.text('Copiar'), findsWidgets);
    final buttons = find.byType(TextButton).evaluate().toList();
    expect(buttons, isNotEmpty);
    for (final button in buttons) {
      final size = tester.getSize(find.byWidget(button.widget));
      expect(size.height, inInclusiveRange(36, 48));
    }
    // 'Copiar' at platform size, not interface scale: well under the
    // ~127 px it measured with the scale inherited.
    final copy = find.widgetWithText(TextButton, 'Copiar');
    expect(tester.getSize(copy).width, lessThan(110));
    expect(tester.takeException(), isNull);
  });
}
