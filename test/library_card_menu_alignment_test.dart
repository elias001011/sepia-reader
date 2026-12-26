import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

/// Regression: in the standard card grid the "..." menu of a folder
/// card sat 2px lower than a document card's (the folder's 52-high
/// icon box made its top row taller than the document's 48-high icon
/// buttons), so menus in the same row looked misaligned. Measured
/// before the fix: folder menu center 42px from the card top,
/// document 40px, both 40px from the right edge. The compact grid
/// was already aligned (28px / 36px for every card).
void main() {
  for (final layout in ['standard', 'grid']) {
    testWidgets('$layout card menus share one alignment', (tester) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'sepia.settings.v1': jsonEncode(
          AppSettings(localeCode: 'en', libraryLayout: layout).toJson(),
        ),
      });
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      await controller.createFolder(name: 'Archive');
      await controller.createDocument(title: 'First');
      await controller.createDocument(title: 'Second');
      await tester.pumpWidget(SepiaApp(controller: controller));
      await tester.pumpAndSettle();

      final menus = find.byIcon(Icons.more_vert);
      expect(menus, findsWidgets);
      // Offset of each menu icon's center from its card's top-right
      // corner: identical for folder and document cards alike.
      final offsets = <Offset>{};
      for (var i = 0; i < menus.evaluate().length; i++) {
        final menu = menus.at(i);
        final card = find.ancestor(of: menu, matching: find.byType(Card));
        final cardRect = tester.getRect(card.first);
        final iconCenter = tester.getCenter(menu);
        offsets.add(
          Offset(cardRect.right - iconCenter.dx, iconCenter.dy - cardRect.top),
        );
      }
      expect(offsets, hasLength(1), reason: '$layout menu offsets: $offsets');
    });
  }
}
