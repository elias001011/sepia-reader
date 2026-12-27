const supportedDocumentExtensions = <String>{
  'md',
  'markdown',
  'txt',
  'text',
  'htm',
  'dart',
  'js',
  'ts',
  'json',
  'yaml',
  'yml',
  'html',
  'css',
  'py',
  'java',
  'kt',
  'swift',
  'sh',
  'sql',
  'xml',
};

const maxImportedFileBytes = 5 * 1024 * 1024;

/// Caps for one import batch, however the files arrive (picker,
/// drop, folder). The per-file cap alone let a folder of thousands
/// of files load entirely into memory and land as one giant library
/// snapshot to write and push; past these, files are counted as
/// skipped and the rest still imports.
const maxImportedFiles = 1000;
const maxImportedTotalBytes = 50 * 1024 * 1024;

bool isSupportedDocumentPath(String path) {
  final filename = path.replaceAll('\\', '/').split('/').last;
  final dot = filename.lastIndexOf('.');
  if (dot <= 0 || dot == filename.length - 1) return false;
  return supportedDocumentExtensions.contains(
    filename.substring(dot + 1).toLowerCase(),
  );
}
