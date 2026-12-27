import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/models/library_folder.dart';
import 'package:sepia_reader/services/library_sort.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

LibraryDocument _doc(
  String id, {
  String? title,
  String content = 'x',
  String extension = 'md',
  DateTime? createdAt,
  DateTime? updatedAt,
  bool isFavorite = false,
}) => LibraryDocument(
  id: id,
  title: title ?? id,
  content: content,
  extension: extension,
  createdAt: createdAt ?? DateTime(2026, 1, 1),
  updatedAt: updatedAt ?? DateTime(2026, 1, 1),
  isFavorite: isFavorite,
);

List<String> _ids(List<LibraryDocument> documents) => [
  for (final document in documents) document.id,
];

void main() {
  test('nome ordena com acento e número natural', () {
    final names = ['Zebra', 'Água', 'Capítulo 10', 'Capítulo 2', 'Época'];
    names.sort(compareLibraryNames);
    expect(names, ['Água', 'Capítulo 2', 'Capítulo 10', 'Época', 'Zebra']);
  });

  group('sortLibraryDocuments', () {
    final docs = [
      _doc(
        'bravo',
        title: 'Bravo',
        content: 'xxxxx',
        extension: 'txt',
        createdAt: DateTime(2026, 2, 1),
        updatedAt: DateTime(2026, 3, 1),
      ),
      _doc(
        'alpha',
        title: 'alpha',
        content: 'xx',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 5, 1),
        isFavorite: true,
      ),
      _doc(
        'charlie',
        title: 'Charlie',
        content: 'xxxxxxxxxx',
        createdAt: DateTime(2026, 4, 1),
        updatedAt: DateTime(2026, 2, 1),
      ),
    ];

    test('recent descending is the order the library always had', () {
      // Favourites first, then most recently edited.
      expect(
        _ids(
          sortLibraryDocuments(
            docs,
            sort: LibrarySort.recent,
            ascending: false,
          ),
        ),
        ['alpha', 'bravo', 'charlie'],
      );
      expect(
        _ids(
          sortLibraryDocuments(docs, sort: LibrarySort.recent, ascending: true),
        ),
        ['charlie', 'bravo', 'alpha'],
      );
    });

    test('name, created, edited, size and type, both directions', () {
      List<String> sorted(LibrarySort sort, bool ascending) =>
          _ids(sortLibraryDocuments(docs, sort: sort, ascending: ascending));
      expect(sorted(LibrarySort.name, true), ['alpha', 'bravo', 'charlie']);
      expect(sorted(LibrarySort.name, false), ['charlie', 'bravo', 'alpha']);
      expect(sorted(LibrarySort.created, false), ['charlie', 'bravo', 'alpha']);
      expect(sorted(LibrarySort.created, true), ['alpha', 'bravo', 'charlie']);
      // Edited ignores the favourite head start recent gives.
      expect(sorted(LibrarySort.edited, false), ['alpha', 'bravo', 'charlie']);
      expect(sorted(LibrarySort.size, false), ['charlie', 'bravo', 'alpha']);
      expect(sorted(LibrarySort.size, true), ['alpha', 'bravo', 'charlie']);
      expect(sorted(LibrarySort.type, true), ['alpha', 'charlie', 'bravo']);
      expect(sorted(LibrarySort.type, false), ['bravo', 'alpha', 'charlie']);
    });

    test('opened: newest first, never-opened last in both directions', () {
      final lastOpened = {
        'bravo': DateTime(2026, 6, 1),
        'charlie': DateTime(2026, 7, 1),
      };
      expect(
        _ids(
          sortLibraryDocuments(
            docs,
            sort: LibrarySort.opened,
            ascending: false,
            lastOpened: lastOpened,
          ),
        ),
        ['charlie', 'bravo', 'alpha'],
      );
      expect(
        _ids(
          sortLibraryDocuments(
            docs,
            sort: LibrarySort.opened,
            ascending: true,
            lastOpened: lastOpened,
          ),
        ),
        ['bravo', 'charlie', 'alpha'],
      );
    });

    test('does not mutate the input list', () {
      final input = [...docs];
      sortLibraryDocuments(input, sort: LibrarySort.name, ascending: true);
      expect(_ids(input), ['bravo', 'alpha', 'charlie']);
    });
  });

  group('sortLibraryFolders', () {
    final folders = [
      LibraryFolder(
        id: 'zeta',
        name: 'Zeta',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 5, 1),
      ),
      LibraryFolder(
        id: 'alfa',
        name: 'Alfa',
        createdAt: DateTime(2026, 3, 1),
        updatedAt: DateTime(2026, 2, 1),
      ),
    ];

    test('name/created/edited follow the choice and direction', () {
      List<String> sorted(LibrarySort sort, bool ascending) => [
        for (final folder in sortLibraryFolders(
          folders,
          sort: sort,
          ascending: ascending,
        ))
          folder.id,
      ];
      expect(sorted(LibrarySort.name, true), ['alfa', 'zeta']);
      expect(sorted(LibrarySort.name, false), ['zeta', 'alfa']);
      expect(sorted(LibrarySort.created, false), ['alfa', 'zeta']);
      expect(sorted(LibrarySort.edited, false), ['zeta', 'alfa']);
    });

    test('fields a folder has no value for fall back to name A–Z', () {
      for (final sort in [
        LibrarySort.recent,
        LibrarySort.opened,
        LibrarySort.size,
        LibrarySort.type,
      ]) {
        expect(
          [
            for (final folder in sortLibraryFolders(
              folders,
              sort: sort,
              ascending: false,
            ))
              folder.id,
          ],
          ['alfa', 'zeta'],
          reason: '$sort',
        );
      }
    });
  });

  test('settings default to the old order and round-trip the choice', () {
    expect(const AppSettings().librarySort, 'recent');
    expect(const AppSettings().librarySortAscending, isFalse);
    expect(AppSettings.fromJson({}).librarySort, 'recent');
    final restored = AppSettings.fromJson(
      const AppSettings(
        librarySort: 'size',
        librarySortAscending: true,
      ).toJson(),
    );
    expect(restored.librarySort, 'size');
    expect(restored.librarySortAscending, isTrue);
    expect(LibrarySort.parse('from-a-newer-build'), LibrarySort.recent);
    expect(LibrarySort.parse(null), LibrarySort.recent);
  });

  Future<AppController> seedLibrary() async {
    final stamp = DateTime(2026, 8, 31);
    SharedPreferences.setMockInitialValues({
      'sepia.settings.v1': jsonEncode(
        const AppSettings(localeCode: 'en').toJson(),
      ),
      'sepia.syncconfig.v1': jsonEncode({
        'syncEnabled': false,
        'syncServerUrl': '',
      }),
      'sepia.documents.v1': jsonEncode([
        _doc(
          'bravo',
          title: 'Bravo',
          createdAt: stamp,
          updatedAt: DateTime(2026, 8, 30),
        ).toJson(),
        _doc(
          'alpha',
          title: 'Alpha',
          createdAt: stamp,
          updatedAt: DateTime(2026, 8, 29),
        ).toJson(),
        _doc(
          'charlie',
          title: 'Charlie',
          createdAt: stamp,
          updatedAt: DateTime(2026, 8, 31),
        ).toJson(),
      ]),
    });
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();
    return controller;
  }

  testWidgets('folha de ordenação reordena a grade e persiste a escolha', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await seedLibrary();
    await tester.pumpWidget(SepiaApp(controller: controller));
    await tester.pumpAndSettle();

    double topOf(String title) => tester.getTopLeft(find.text('$title.md')).dy;
    // Default: most recently edited first.
    expect(topOf('Charlie'), lessThan(topOf('Bravo')));
    expect(topOf('Bravo'), lessThan(topOf('Alpha')));

    await tester.tap(find.byTooltip('Sort library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(controller.settings.librarySort, 'name');
    expect(controller.settings.librarySortAscending, isTrue);

    // Flip the direction in the same sheet.
    await tester.tap(find.text('Descending'));
    await tester.pumpAndSettle();
    expect(controller.settings.librarySortAscending, isFalse);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(topOf('Charlie'), lessThan(topOf('Bravo')));
    expect(topOf('Bravo'), lessThan(topOf('Alpha')));

    // The choice is in the persisted settings, not just in memory.
    final prefs = await SharedPreferences.getInstance();
    final saved = AppSettings.fromJson(
      Map<String, dynamic>.from(
        jsonDecode(prefs.getString('sepia.settings.v1')!) as Map,
      ),
    );
    expect(saved.librarySort, 'name');
    expect(saved.librarySortAscending, isFalse);
    expect(tester.takeException(), isNull);
  });

  test('última abertura é registro local: persiste e relê, sem tocar '
      'no documento', () async {
    final controller = await seedLibrary();
    final before = controller.documentById('alpha')!;
    controller.markDocumentOpened('alpha', at: DateTime(2026, 9, 1, 10));
    expect(controller.lastOpenedAt('alpha'), DateTime(2026, 9, 1, 10));
    // Opening must not look like an edit.
    expect(controller.documentById('alpha')!.updatedAt, before.updatedAt);
    await pumpEventQueue();
    final reopened = AppController(updateChecker: offlineUpdateChecker());
    await reopened.initialize();
    expect(reopened.lastOpenedAt('alpha')!.toLocal(), DateTime(2026, 9, 1, 10));
  });
}
