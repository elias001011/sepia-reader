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
  final fileName = '${document.title}.${document.extension}';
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
