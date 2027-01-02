import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/folder_import.dart';
import 'folder_import_rules.dart';

Future<FolderImportSelection?> pickDocumentFolder() async {
  final selectedPath = await FilePicker.getDirectoryPath(dialogTitle: 'Sépia');
  if (selectedPath == null) return null;

  final directory = Directory(selectedPath);
  if (!await directory.exists()) {
    throw const FileSystemException('The selected folder is not accessible.');
  }
  return scanDocumentFolder(directory);
}

/// Reads every importable file under [directory]. One unreadable
/// file (permissions, vanished mid-scan) is skipped and counted,
/// never aborting the whole batch; the same for a subdirectory the
/// listing cannot enter — what was already collected still imports.
/// Count and total-size caps bound the batch however large the
/// folder is.
@visibleForTesting
Future<FolderImportSelection> scanDocumentFolder(
  Directory directory, {
  int maxFiles = maxImportedFiles,
  int maxTotalBytes = maxImportedTotalBytes,
}) async {
  final normalizedRoot = directory.absolute.path.replaceAll('\\', '/');
  final rootName = normalizedRoot
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .last;
  final files = <FolderImportFile>[];
  var skipped = 0;
  var totalBytes = 0;

  try {
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final normalizedPath = entity.absolute.path.replaceAll('\\', '/');
      final relativePath = normalizedPath.startsWith('$normalizedRoot/')
          ? normalizedPath.substring(normalizedRoot.length + 1)
          : normalizedPath.split('/').last;
      if (!isSupportedDocumentPath(relativePath) || files.length >= maxFiles) {
        skipped++;
        continue;
      }
      try {
        final length = await entity.length();
        if (length > maxImportedFileBytes ||
            totalBytes + length > maxTotalBytes) {
          skipped++;
          continue;
        }
        final bytes = await entity.readAsBytes();
        totalBytes += bytes.length;
        files.add(FolderImportFile(relativePath: relativePath, bytes: bytes));
      } catch (_) {
        // Unreadable is a property of this file, not of the import.
        skipped++;
      }
    }
  } catch (_) {
    // The listing itself failed partway (a subdirectory without
    // permission): import what was collected instead of nothing.
    skipped++;
  }

  return FolderImportSelection(
    folderName: rootName,
    files: files,
    skippedFiles: skipped,
  );
}
