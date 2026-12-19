import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/services/document_io.dart';

/// Regression: Android export landed as a 0-byte file while reporting
/// success (file_picker dropped the mime type, `.md` resolved to
/// `*/*`). The Android path now goes through our own channel, which
/// writes and verifies; these tests pin the Dart side of that contract.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dev.elias.sepia_reader/export');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  LibraryDocument document({String content = '# Título\n\ncorpo çãõ'}) =>
      LibraryDocument(
        id: 'doc',
        title: 'nota',
        content: content,
        extension: 'md',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('passa bytes, nome e mime real ao canal e aceita o tamanho '
      'verificado', () async {
    MethodCall? seen;
    messenger.setMockMethodCallHandler(channel, (call) async {
      seen = call;
      final args = call.arguments as Map;
      return (args['bytes'] as Uint8List).length;
    });
    final outcome = await exportDocumentForTest(
      document(),
      useAndroidChannel: true,
    );
    expect(outcome, ExportOutcome.saved);
    expect(seen?.method, 'saveFile');
    final args = seen!.arguments as Map;
    expect(args['fileName'], 'nota.md');
    expect(args['mimeType'], 'text/markdown');
    expect(utf8.decode(args['bytes'] as Uint8List), '# Título\n\ncorpo çãõ');
  });

  test('cancelamento no seletor continua cancelled', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(
      await exportDocumentForTest(document(), useAndroidChannel: true),
      ExportOutcome.cancelled,
    );
  });

  test('tamanho divergente (0 B) vira erro, nunca sucesso', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => 0);
    await expectLater(
      exportDocumentForTest(document(), useAndroidChannel: true),
      throwsA(isA<ExportException>()),
    );
  });

  test('erro do canal propaga', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async =>
          throw PlatformException(code: 'export_failed', message: 'boom'),
    );
    await expectLater(
      exportDocumentForTest(document(), useAndroidChannel: true),
      throwsA(isA<PlatformException>()),
    );
  });
}
