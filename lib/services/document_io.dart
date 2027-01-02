import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/library_document.dart';

/// What became of an export attempt.
enum ExportOutcome {
  /// The bytes were written to the location the user chose.
  saved,

  /// The user dismissed the save dialog without picking a location.
  cancelled,
}

/// The export could not be verified as written. Surfaced to the user
/// instead of a false "exported": a save dialog that creates a 0-byte
/// file and reports success is worse than an honest error.
class ExportException implements Exception {
  const ExportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Own Android channel (see MainActivity): ACTION_CREATE_DOCUMENT with
/// the real mime type, the write done by our own code, and the size
/// verified afterwards.
const _androidExportChannel = MethodChannel('dev.elias.sepia_reader/export');

/// Writes [document] out through the platform's own "save file" dialog.
///
/// Android goes through our own channel, not file_picker: the plugin
/// ignores the mime type it is handed, derives one from the extension,
/// and `.md` is unknown to Android's MimeTypeMap, so the intent went
/// out as `*/*`, the picker created a 0-byte file, the plugin's write
/// never landed on the device — and it still reported success. The
/// channel passes the real mime type, writes through
/// `openFileDescriptor(uri, "wt")` itself (flush + sync before
/// close), verifies the resulting size before reporting saved, and
/// nudges the provider (notify + media scan) when its reported size
/// is stale — the Downloads root registers new files as 0 B and its
/// listing reads that column. iOS/desktop/web keep file_picker,
/// which works there.
Future<ExportOutcome> exportDocument(LibraryDocument document) =>
    exportDocumentForTest(
      document,
      useAndroidChannel:
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
    );

/// Test seam: [useAndroidChannel] picks the path, and the Android path
/// talks to [_androidExportChannel], which tests mock.
@visibleForTesting
Future<ExportOutcome> exportDocumentForTest(
  LibraryDocument document, {
  required bool useAndroidChannel,
}) async {
  final bytes = Uint8List.fromList(utf8.encode(document.content));
  final fileName = exportFileName(document);
  final mimeType = _mimeFor(document.extension);
  if (useAndroidChannel) {
    final written = await _androidExportChannel.invokeMethod<int>('saveFile', {
      'fileName': fileName,
      'mimeType': mimeType,
      'bytes': bytes,
    });
    if (written == null) return ExportOutcome.cancelled;
    // The native side already verified, but never trust a success
    // report that disagrees with what we handed over.
    if (written != bytes.length) {
      throw ExportException('export wrote $written of ${bytes.length} bytes');
    }
    return ExportOutcome.saved;
  }
  final result = await FilePicker.saveFile(
    dialogTitle: 'Sépia',
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
  );
  return result == null ? ExportOutcome.cancelled : ExportOutcome.saved;
}

String _mimeFor(String extension) => switch (extension.toLowerCase()) {
  'md' || 'markdown' => 'text/markdown',
  'json' => 'application/json',
  'yaml' || 'yml' => 'application/yaml',
  'xml' => 'application/xml',
  'sql' => 'application/sql',
  'html' || 'htm' => 'text/html',
  'csv' => 'text/csv',
  _ => 'text/plain',
};

/// The file name an export is offered under. A document title is
/// free text — it can hold path separators, `:`/`?` and friends
/// that save dialogs reject or mangle, end with the extension
/// already (`foo.md` exporting as `foo.md.md`), or run past the
/// 255-byte name limit. Sanitize once, here, for every platform.
@visibleForTesting
String exportFileName(LibraryDocument document) {
  final extension = document.extension.toLowerCase().replaceAll(
    RegExp(r'[^a-z0-9]'),
    '',
  );
  var title = document.title.trim();
  if (extension.isNotEmpty && title.toLowerCase().endsWith('.$extension')) {
    title = title.substring(0, title.length - extension.length - 1);
  }
  title = title
      .replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f\x7f]'), '-')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Trailing dots/spaces are stripped by some filesystems, which
  // would silently rename the file; leading dots hide it.
  title = title.replaceAll(RegExp(r'^[.\s-]+|[.\s-]+$'), '');
  if (title.isEmpty) title = 'document';
  // The common name limit is 255 bytes, not characters: capping at
  // a character count either wastes most of it on ASCII or blows
  // past it with multibyte text (180 CJK characters are 540 bytes,
  // and the save dialog then fails or mangles the name), and a
  // substring cut can split a surrogate pair in half. Cap the
  // whole name — title, dot and extension — in UTF-8 bytes,
  // walking whole runes so no character is ever split. An
  // extension past any real one is cut first, so the title always
  // keeps room.
  final cappedExtension = extension.length > 32
      ? extension.substring(0, 32)
      : extension;
  final suffix = cappedExtension.isEmpty ? '' : '.$cappedExtension';
  final titleBudget = 255 - utf8.encode(suffix).length;
  if (utf8.encode(title).length > titleBudget) {
    final kept = StringBuffer();
    var bytes = 0;
    for (final rune in title.runes) {
      final char = String.fromCharCode(rune);
      final charBytes = utf8.encode(char).length;
      if (bytes + charBytes > titleBudget) break;
      kept.write(char);
      bytes += charBytes;
    }
    // The cut can land after a dot, space or dash the strip above
    // would have removed, or between a character and its joining
    // marks; neither belongs at the end of a file name.
    title = kept.toString().replaceAll(RegExp(r'[.\s\u200d\ufe0f-]+$'), '');
    if (title.isEmpty) title = 'document';
  }
  return '$title$suffix';
}
