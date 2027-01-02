import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/models/folder_import.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/models/library_folder.dart';
import 'package:sepia_reader/services/document_io.dart';
import 'package:sepia_reader/services/document_kind.dart';
import 'package:sepia_reader/services/folder_import_rules.dart';
import 'package:sepia_reader/services/folder_importer_io.dart';
import 'package:sepia_reader/services/storage_service.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

/// A storage whose folder writes fail once, as a full disk would.
class _FailOnceFoldersStorage extends StorageService {
  bool failFolders = false;

  @override
  Future<void> saveFolders(
    List<LibraryFolder> folders, {
    List<LibraryFolder>? changed,
  }) {
    if (failFolders) {
      failFolders = false;
      return Future.error(StateError('disk full'));
    }
    return super.saveFolders(folders, changed: changed);
  }
}

/// A storage whose document writes fail once: the folders of an
/// import land, the documents do not.
class _FailOnceDocumentsStorage extends StorageService {
  bool failDocuments = false;

  @override
  Future<void> saveDocuments(
    List<LibraryDocument> documents, {
    List<LibraryDocument>? changed,
  }) {
    if (failDocuments) {
      failDocuments = false;
      return Future.error(StateError('disk full'));
    }
    return super.saveDocuments(documents, changed: changed);
  }
}

LibraryDocument _doc(String title, String extension) => LibraryDocument(
  id: 'd',
  title: title,
  content: 'texto',
  extension: extension,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('nome de exportação', () {
    test('sanitiza separadores e caracteres proibidos', () {
      expect(
        exportFileName(_doc('a/b\\c:d?e*f"g<h>i|j', 'md')),
        'a-b-c-d-e-f-g-h-i-j.md',
      );
    });

    test('não duplica a extensão', () {
      expect(exportFileName(_doc('nota.md', 'md')), 'nota.md');
      expect(exportFileName(_doc('nota.MD', 'md')), 'nota.md');
      expect(exportFileName(_doc('nota.txt', 'md')), 'nota.txt.md');
    });

    test('título só de símbolos vira nome válido e longo é cortado', () {
      expect(exportFileName(_doc('///', 'md')), 'document.md');
      expect(exportFileName(_doc('...', 'txt')), 'document.txt');
      final long = exportFileName(_doc('x' * 400, 'md'));
      expect(utf8.encode(long).length, 255);
      expect(long, endsWith('.md'));
    });

    test('teto é em bytes UTF-8, sem partir caractere', () {
      // 180 characters of CJK are 540 bytes: a character cap blew
      // the 255-byte name limit the save dialog enforces.
      final cjk = exportFileName(_doc('漢' * 200, 'md'));
      expect(utf8.encode(cjk).length, lessThanOrEqualTo(255));
      expect(cjk, endsWith('.md'));
      expect(cjk.runes.where((rune) => rune == 0x6f22), hasLength(84));

      // Emoji are surrogate pairs: cutting by code units left a
      // lone surrogate at the end of the name.
      final emoji = exportFileName(_doc('😀' * 200, 'md'));
      expect(utf8.encode(emoji).length, lessThanOrEqualTo(255));
      final emojiTitle = emoji.substring(0, emoji.length - 3);
      expect(emojiTitle.runes, everyElement(0x1f600));
      expect(emojiTitle.length, emojiTitle.runes.length * 2);

      // A multibyte character that does not fit whole is left out,
      // not halved: 251 ASCII + 'é' (2 bytes) over a 252 budget.
      final boundary = exportFileName(_doc('${'a' * 251}ébbb', 'md'));
      expect(boundary, '${'a' * 251}.md');

      // The cut does not leave a trailing dot/space behind.
      final dotted = exportFileName(_doc('${'a' * 250}. ${'b' * 50}', 'md'));
      expect(dotted, '${'a' * 250}.md');
    });
  });

  group('decodificação de importação', () {
    test('Latin-1 com acentos não vira replacement character', () {
      final bytes = latin1.encode('Capítulo um: a ação do coração.');
      expect(decodeImportedText(bytes), 'Capítulo um: a ação do coração.');
    });

    test('UTF-8 continua UTF-8, BOM sai', () {
      expect(decodeImportedText(utf8.encode('Capítulo çãõ')), 'Capítulo çãõ');
      expect(
        decodeImportedText(
          Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('Oi')]),
        ),
        'Oi',
      );
    });

    test('UTF-8 com um byte ruim não vira mojibake inteiro', () {
      final bytes = Uint8List.fromList([
        ...utf8.encode('Ação e coração, atenção: '),
        0xFF,
        ...utf8.encode(' fim'),
      ]);
      final decoded = decodeImportedText(bytes);
      expect(decoded, contains('Ação e coração'));
      expect(decoded, isNot(contains('Ã')));
    });
  });

  group('tetos de importação', () {
    test('importFolder para no teto de arquivos e conta o resto', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final result = await controller.importFolder(
        FolderImportSelection(
          folderName: 'Grande',
          skippedFiles: 0,
          files: [
            for (var i = 0; i < maxImportedFiles + 3; i++)
              FolderImportFile(
                relativePath: 'doc$i.md',
                bytes: Uint8List.fromList(utf8.encode('texto $i')),
              ),
          ],
        ),
      );
      expect(result.imported, maxImportedFiles);
      expect(result.rejected, 3);
      controller.dispose();
    });

    test('importDocuments devolve só o que coube no teto', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final imported = await controller.importDocuments([
        for (var i = 0; i < maxImportedFiles + 2; i++)
          (title: 'doc$i', extension: 'md', content: 'texto'),
      ]);
      expect(imported, maxImportedFiles);
      controller.dispose();
    });

    test('scan de pasta respeita teto de contagem e de total', () async {
      final dir = await Directory.systemTemp.createTemp('sepia-import-');
      addTearDown(() => dir.delete(recursive: true));
      for (var i = 0; i < 5; i++) {
        await File('${dir.path}/doc$i.md').writeAsString('x' * 100);
      }
      await File('${dir.path}/foto.png').writeAsString('não é texto');
      final byCount = await scanDocumentFolder(dir, maxFiles: 3);
      expect(byCount.files, hasLength(3));
      expect(byCount.skippedFiles, 3); // 2 over the cap + the .png
      final byTotal = await scanDocumentFolder(dir, maxTotalBytes: 250);
      expect(byTotal.files, hasLength(2));
      expect(byTotal.skippedFiles, 4);
    });

    test('importFolder importa Latin-1 legível', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      final result = await controller.importFolder(
        FolderImportSelection(
          folderName: 'Antiga',
          skippedFiles: 0,
          files: [
            FolderImportFile(
              relativePath: 'capitulo.txt',
              bytes: latin1.encode('O coração da ação.'),
            ),
          ],
        ),
      );
      expect(result.imported, 1);
      final root = controller.foldersIn(null).single;
      expect(
        controller.documentsIn(root.id).single.content,
        'O coração da ação.',
      );
      controller.dispose();
    });
  });

  group('rollback de importação', () {
    FolderImportSelection selection() => FolderImportSelection(
      folderName: 'Importada',
      skippedFiles: 0,
      files: [
        FolderImportFile(
          relativePath: 'capitulo.md',
          bytes: Uint8List.fromList(utf8.encode('texto importado')),
        ),
        FolderImportFile(
          relativePath: 'sub/outro.md',
          bytes: Uint8List.fromList(utf8.encode('outro texto')),
        ),
      ],
    );

    Future<List<dynamic>> diskRecords(String key) async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      return raw == null ? [] : jsonDecode(raw) as List<dynamic>;
    }

    bool hasLive(List<dynamic> records, String name) => records.any(
      (record) =>
          (record as Map)['deletedAt'] == null &&
          (record['title'] == name || record['name'] == name),
    );

    // Whichever collection landed before the failure, the rollback
    // compensates it on disk (tombstones), and a later save —
    // which merges with the disk — does not resurrect the import
    // the user was told had failed.
    Future<void> expectRolledBack(AppController controller) async {
      expect(controller.foldersIn(null), isEmpty);
      expect(
        controller.documents.map((document) => document.title),
        isNot(contains(anyOf('capitulo', 'outro'))),
      );
      expect(
        hasLive(await diskRecords('sepia.folders.v1'), 'Importada'),
        isFalse,
      );
      expect(
        hasLive(await diskRecords('sepia.documents.v1'), 'capitulo'),
        isFalse,
      );
      await controller.createFolder(name: 'Depois');
      await controller.createDocument(title: 'Depois', content: 'texto');
      expect(controller.foldersIn(null).map((folder) => folder.name), [
        'Depois',
      ]);
      expect(
        controller.documents.map((document) => document.title),
        isNot(contains(anyOf('capitulo', 'outro'))),
      );
      expect(
        hasLive(await diskRecords('sepia.folders.v1'), 'Importada'),
        isFalse,
      );
      expect(
        hasLive(await diskRecords('sepia.documents.v1'), 'capitulo'),
        isFalse,
      );
    }

    test('pastas falhando não deixa importação parcial', () async {
      final storage = _FailOnceFoldersStorage();
      final controller = AppController(
        storage: storage,
        updateChecker: offlineUpdateChecker(),
      );
      await controller.initialize();
      storage.failFolders = true;
      await expectLater(controller.importFolder(selection()), throwsStateError);
      await expectRolledBack(controller);
      controller.dispose();
    });

    test('documentos falhando compensa as pastas que pousaram', () async {
      final storage = _FailOnceDocumentsStorage();
      final controller = AppController(
        storage: storage,
        updateChecker: offlineUpdateChecker(),
      );
      await controller.initialize();
      storage.failDocuments = true;
      await expectLater(controller.importFolder(selection()), throwsStateError);
      await expectRolledBack(controller);
      controller.dispose();
    });
  });
}
