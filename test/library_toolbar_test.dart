import 'dart:convert';
import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/screens/folder_destination_sheet.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

void main() {
  for (final layout in ['standard', 'grid', 'list']) {
    testWidgets(
      '$layout uses one toolbar and moves the selected files together',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 850);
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
        final parent = await controller.createFolder(name: 'Archive');
        final child = await controller.createFolder(
          name: 'Drafts',
          parentId: parent.id,
        );
        final leaf = await controller.createFolder(
          name: 'Volume 1',
          parentId: child.id,
        );
        final first = await controller.createDocument(title: 'First');
        final second = await controller.createDocument(title: 'Second');
        await tester.pumpWidget(SepiaApp(controller: controller));
        await tester.pumpAndSettle();

        final toolbar = find.byKey(const ValueKey('library-toolbar'));
        final initialSize = tester.getSize(toolbar);
        expect(
          find.descendant(of: toolbar, matching: find.byType(TextField)),
          findsNothing,
        );
        expect(find.byTooltip('Search by title or content…'), findsOneWidget);
        expect(
          find.descendant(
            of: toolbar,
            matching: find.byIcon(Icons.menu_book_rounded),
          ),
          findsOneWidget,
        );
        final entryMenu = find.byIcon(Icons.more_vert);
        expect(entryMenu, findsWidgets);

        Offset titleOffset(String title) {
          final text = find.text(title);
          final card = find.ancestor(of: text, matching: find.byType(Card));
          return tester.getTopLeft(text) - tester.getTopLeft(card.first);
        }

        await tester.ensureVisible(find.text('First.md'));
        final semantics = tester.ensureSemantics();
        final firstOrigin = titleOffset('First.md');
        final secondOrigin = titleOffset('Second.md');
        await tester.longPress(find.text('First.md'));
        await tester.pumpAndSettle();
        expect(titleOffset('First.md'), firstOrigin);
        expect(titleOffset('Second.md'), secondOrigin);
        CheckedState selectedState(String title) => tester
            .getSemantics(find.text(title))
            .getSemanticsData()
            .flagsCollection
            .isChecked;
        expect(selectedState('First.md'), CheckedState.isTrue);
        expect(selectedState('Second.md'), CheckedState.isFalse);
        await tester.tap(find.text('Second.md'));
        await tester.pumpAndSettle();
        expect(selectedState('Second.md'), CheckedState.isTrue);
        semantics.dispose();

        expect(tester.getSize(toolbar), initialSize);
        expect(entryMenu, findsNothing);
        expect(find.byTooltip('Move selected items…'), findsOneWidget);
        await tester.tap(find.byTooltip('Move selected items…'));
        await tester.pumpAndSettle();

        final picker = find.byType(FolderDestinationSheet);
        Finder inside(Finder finder) =>
            find.descendant(of: picker, matching: finder);
        expect(inside(find.text('Drafts')), findsNothing);
        expect(inside(find.text('Volume 1')), findsNothing);
        await tester.tap(inside(find.byTooltip('Show subfolders of Archive')));
        await tester.pumpAndSettle();
        expect(inside(find.text('Drafts')), findsOneWidget);
        expect(inside(find.text('Volume 1')), findsNothing);
        await tester.tap(inside(find.byTooltip('Show subfolders of Drafts')));
        await tester.pumpAndSettle();
        final archive = inside(find.text('Archive'));
        final volume = inside(find.text('Volume 1'));
        expect(
          tester.getTopLeft(volume).dx,
          greaterThan(tester.getTopLeft(archive).dx),
        );
        await tester.tap(volume);
        await tester.pumpAndSettle();
        expect(controller.documentById(first.id)?.folderId, leaf.id);
        expect(controller.documentById(second.id)?.folderId, leaf.id);
        expect(inside(find.text('Archive')), findsNothing);
        expect(tester.getSize(toolbar), initialSize);
      },
    );
  }

  for (final width in [320.0, 1024.0]) {
    testWidgets('search releases the keyboard and keeps alignment at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 740);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      SharedPreferences.setMockInitialValues({
        'sepia.libraryIntroSeen.v1': true,
        'sepia.settings.v1': jsonEncode(
          const AppSettings(
            localeCode: 'en',
            libraryLayout: 'list',
            ttsEnabled: false,
          ).toJson(),
        ),
      });
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      await controller.createDocument(title: 'First');
      await tester.pumpWidget(SepiaApp(controller: controller));
      await tester.pumpAndSettle();

      final search = find.byTooltip('Search by title or content…');
      final settings = find.byTooltip('Settings');
      final field = find.byKey(const ValueKey('library-search'));
      final toolbar = find.byKey(const ValueKey('library-toolbar'));
      final title = find.text('Library');
      final origin = tester.getTopLeft(title);
      final searchButtonPosition = tester.getCenter(search);
      final settingsPosition = tester.getCenter(settings);
      expect(origin.dx, 16);
      expect(origin.dy - tester.getBottomLeft(toolbar).dy, lessThan(25));
      expect(settingsPosition.dy, closeTo(searchButtonPosition.dy, 1));
      expect(
        settingsPosition.dx - searchButtonPosition.dx,
        inInclusiveRange(36, 44),
      );

      await tester.tap(search);
      await tester.pumpAndSettle();
      final focus = tester.widget<TextField>(field).focusNode!;
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.getTopLeft(title), origin);
      final close = find.byTooltip('Close');
      expect(tester.getCenter(close), searchButtonPosition);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.getTopLeft(title), origin);

      await tester.tap(search);
      await tester.pumpAndSettle();
      await tester.tap(find.text('First.md'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
    });
  }
}
