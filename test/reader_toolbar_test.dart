import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/state/app_controller.dart';

import 'support/offline_updates.dart';

/// The reader bar keeps editor-sized buttons (48 px target, 24 px
/// icon) and only folds actions into the overflow sheet when they
/// truly do not fit, cutting from the least important: settings,
/// then AI, listen and chapters. Bookmarks never fold.
void main() {
  Future<void> openReaderAt(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'sepia.settings.v1': jsonEncode(
        const AppSettings(localeCode: 'pt_BR', ttsEnabled: true).toJson(),
      ),
    });
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    await controller.createDocument(
      title: 'Fic',
      content: '# Capítulo um\n\nTexto.\n\n## Capítulo dois\n\nMais texto.',
    );
    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Fic.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fic.md'));
    await tester.pumpAndSettle();
    final readingMode = find.byTooltip('Modo leitura');
    await tester.tap(
      readingMode.evaluate().isNotEmpty
          ? readingMode
          : find.widgetWithText(FilledButton, 'Modo leitura'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  void expectButtonSize(WidgetTester tester, String tooltip) {
    final button = find.byTooltip(tooltip);
    expect(button, findsOneWidget, reason: tooltip);
    expect(tester.getSize(button), const Size(48, 48), reason: tooltip);
    final icon = tester.widget<Icon>(
      find.descendant(of: button, matching: find.byType(Icon)),
    );
    expect(icon.size ?? 24, 24, reason: tooltip);
  }

  // width -> tooltips that must be folded away (priority order kept)
  final cases = <double, List<String>>{
    320: ['Capítulos', 'Ouvir', 'IA', 'Ajustes'],
    360: ['Ouvir', 'IA', 'Ajustes'],
    390: ['Ouvir', 'IA', 'Ajustes'],
    430: ['IA', 'Ajustes'],
    470: [],
    620: [],
  };

  for (final entry in cases.entries) {
    testWidgets('barra de leitura em ${entry.key.toInt()}px', (tester) async {
      await openReaderAt(tester, entry.key);
      // Bookmarks always visible, always full size.
      expectButtonSize(tester, 'Marcar esta posição');
      expectButtonSize(tester, 'Marcadores');
      const priority = ['Capítulos', 'Ouvir', 'IA', 'Ajustes'];
      for (final tooltip in priority) {
        if (entry.value.contains(tooltip)) {
          expect(find.byTooltip(tooltip), findsNothing, reason: tooltip);
        } else {
          expectButtonSize(tester, tooltip);
        }
      }
      if (entry.value.isEmpty) {
        expect(find.byTooltip('Ações'), findsNothing);
      } else {
        // Folded actions are one tap away, in priority order.
        await tester.tap(find.byTooltip('Ações'));
        await tester.pumpAndSettle();
        var lastY = -1.0;
        for (final label in entry.value) {
          final item = find.text(label);
          expect(item, findsOneWidget, reason: label);
          final y = tester.getTopLeft(item).dy;
          expect(y, greaterThan(lastY), reason: '$label fora de ordem');
          lastY = y;
        }
      }
      expect(tester.takeException(), isNull);
    });
  }
}
