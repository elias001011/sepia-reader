import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:convert/convert.dart' show AccumulatorSink;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'voice_catalog.dart';
import 'supertonic_assets.dart';
import 'voice_store_types.dart';

/// One file in a voice's repository.
@visibleForTesting
class RemoteFile {
  const RemoteFile({
    required this.path,
    required this.size,
    this.sha256,
    this.sourceUrl,
  });
  final String path;
  final int size;
  final String? sha256;
  final String? sourceUrl;
}

/// Downloads, stores and removes on-device voice models.
///
/// Files are fetched individually and streamed straight to disk, rather than
/// pulling the project's published `.tar.bz2`: decompressing bzip2 in Dart
/// runs at roughly 175 ms per megabyte (measured on a desktop, worse on a
/// phone), and it needs the archive *and* its expansion in memory at once —
/// which for a ~400 MB model is not a slow path, it is an impossible one.
/// Streaming per file costs neither, and it makes an interrupted install
/// resumable for free: anything already on disk at the right size is skipped.
Future<String> _sha256FilePath(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

class VoiceStore implements VoiceStorage {
  VoiceStore({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  Directory? _rootCache;

  void close() {
    if (_ownsClient) _client.close();
  }

  static const _manifestName = '.sepia-installed.json';
  static const _concurrency = 4;

  /// Neural voices need a real filesystem and native inference, neither of
  /// which the web build has: there the platform voice is the only engine.
  @override
  bool get isSupported => true;

  Future<Directory> _root() async {
    final cached = _rootCache;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final root = Directory('${base.path}/tts-voices');
    if (!root.existsSync()) root.createSync(recursive: true);
    _rootCache = root;
    return root;
  }

  String _slug(String repo) => repo.replaceAll('/', '__');

  /// Where a voice's files live. Voices that share a repository share this
  /// directory, so installing Kokoro once serves all of its speakers.
  Future<Directory> packDirectory(VoicePack pack) async =>
      Directory('${(await _root()).path}/${_slug(pack.repo)}');

  @override
  Future<bool> isInstalled(VoicePack pack) async {
    final dir = await packDirectory(pack);
    if (!File('${dir.path}/$_manifestName').existsSync()) return false;
    // The model file itself is what must really be there: a manifest left
    // behind by a half-deleted directory should not count as installed.
    if (pack.isSupertonic) {
      try {
        final manifest = jsonDecode(
          await File('${dir.path}/$_manifestName').readAsString(),
        );
        if (manifest is! Map || manifest['revision'] != pack.revision) {
          return false;
        }
        for (final file in pack.files) {
          final local = File('${dir.path}/${file.path}');
          if (!await local.exists() || await local.length() != file.bytes) {
            return false;
          }
        }
        for (final name in ['unicode_indexer.bin', 'voice.bin']) {
          final local = File('${dir.path}/$name');
          if (!await local.exists() || await local.length() == 0) return false;
        }
      } on FileSystemException {
        return false;
      } on FormatException {
        return false;
      }
    }
    final model = File('${dir.path}/${pack.modelFile}');
    if (!model.existsSync() || model.lengthSync() <= 0) return false;
    if (!pack.isSupertonic) {
      // Verify supporting assets exist too, so a half-removed Kokoro/Piper
      // directory cannot pass isInstalled() and crash inside native FFI.
      final tokens = File('${dir.path}/${pack.tokensFile}');
      if (!tokens.existsSync() || tokens.lengthSync() <= 0) return false;
      if (pack.voicesFile != null) {
        final voices = File('${dir.path}/${pack.voicesFile!}');
        if (!voices.existsSync() || voices.lengthSync() <= 0) return false;
      }
      if (!Directory('${dir.path}/${pack.dataDir}').existsSync()) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<List<VoicePack>> installedPacks() async {
    final result = <VoicePack>[];
    for (final pack in voicePacks) {
      if (await isInstalled(pack)) result.add(pack);
    }
    return result;
  }

  /// Bytes a voice occupies on disk.
  Future<int> installedSize(VoicePack pack) async {
    final dir = await packDirectory(pack);
    if (!dir.existsSync()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) total += entity.lengthSync();
    }
    return total;
  }

  @override
  Future<void> remove(VoicePack pack) async {
    final dir = await packDirectory(pack);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  /// Lists a Hugging Face repository.
  @visibleForTesting
  Future<List<RemoteFile>> listRepository(String repo) async {
    final uri = Uri.parse(
      'https://huggingface.co/api/models/$repo/tree/main?recursive=true',
    );
    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode} listing $repo');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) throw const FormatException('unexpected listing');
    final files = <RemoteFile>[];
    for (final item in decoded) {
      if (item is! Map || item['type'] != 'file') continue;
      final path = item['path'] as String?;
      if (path == null || path.startsWith('.git')) continue;
      final lfs = item['lfs'];
      files.add(
        RemoteFile(
          path: path,
          size: (item['size'] as num?)?.toInt() ?? 0,
          sha256: lfs is Map ? lfs['oid'] as String? : null,
        ),
      );
    }
    return files;
  }

  /// Downloads everything a voice needs.
  ///
  /// [shouldCancel] is polled between files, so somebody who changes their
  /// mind partway through a 400 MB download is not stuck waiting for it.
  @override
  Future<void> install(
    VoicePack pack, {
    void Function(VoiceInstallProgress)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final remote = pack.files.isEmpty
        ? await listRepository(pack.repo)
        : [
            for (final file in pack.files)
              RemoteFile(
                path: file.path,
                size: file.bytes,
                sha256: file.sha256,
                sourceUrl: file.sourceUrl,
              ),
          ];
    for (final file in remote) {
      if (file.path.isEmpty ||
          file.path.startsWith('/') ||
          file.path.contains('\\') ||
          file.path.split('/').any((p) => p == '..' || p == '.')) {
        throw const FormatException('unsafe voice file path');
      }
    }
    final dir = await packDirectory(pack);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final manifest = File('${dir.path}/$_manifestName');
    if (await manifest.exists()) await manifest.delete();

    final bytesTotal = remote.fold<int>(0, (sum, file) => sum + file.size);
    var bytesDone = 0;
    var filesDone = 0;

    void report(String? current) => onProgress?.call(
      VoiceInstallProgress(
        filesDone: filesDone,
        filesTotal: remote.length,
        bytesDone: bytesDone,
        bytesTotal: bytesTotal,
        currentFile: current,
      ),
    );

    final pending = <RemoteFile>[];
    for (final file in remote) {
      final target = File('${dir.path}/${file.path}');
      if (target.existsSync() && target.lengthSync() == file.size) {
        if (file.sha256 == null) {
          bytesDone += file.size;
          filesDone++;
          continue;
        }
        final digest = file.size >= 1024 * 1024
            ? await compute(_sha256FilePath, target.path)
            : await _sha256FilePath(target.path);
        if (digest == file.sha256) {
          bytesDone += file.size;
          filesDone++;
          continue;
        }
      }
      pending.add(file);
    }
    report(null);
    if (shouldCancel?.call() ?? false) throw const VoiceInstallCancelled();

    // A handful in flight keeps the connection busy through the long tail of
    // small dictionary files without opening a dozen sockets at once.
    final queue = List<RemoteFile>.from(pending);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (shouldCancel?.call() ?? false) throw const VoiceInstallCancelled();
        final file = queue.removeAt(0);
        report(file.path);
        await _downloadFile(pack, file, dir, shouldCancel);
        bytesDone += file.size;
        filesDone++;
        report(file.path);
      }
    }

    final workers = queue.isEmpty
        ? <Future<void>>[]
        : [for (var i = 0; i < _concurrency && i < queue.length; i++) worker()];
    await Future.wait(workers);

    if (shouldCancel?.call() ?? false) throw const VoiceInstallCancelled();
    // The manifest is written last and is what marks the install complete:
    // without it, a directory of half the files is correctly treated as not
    // installed rather than as a voice that mysteriously fails to load.
    if (pack.isSupertonic && !pack.prepackedSupertonic) {
      await compute(prepareSupertonicAssets, dir.path);
      if (shouldCancel?.call() ?? false) throw const VoiceInstallCancelled();
    }
    File('${dir.path}/$_manifestName').writeAsStringSync(
      jsonEncode({
        'repo': pack.repo,
        'revision': pack.revision,
        'files': remote.length,
        'bytes': bytesTotal,
        'installedAt': DateTime.now().toIso8601String(),
      }),
    );
  }

  Future<void> _downloadFile(
    VoicePack pack,
    RemoteFile file,
    Directory dir,
    bool Function()? shouldCancel,
  ) async {
    final uri = Uri.parse(
      file.sourceUrl ??
          'https://huggingface.co/${pack.repo}/resolve/${pack.revision}/${Uri.encodeFull(file.path)}',
    );
    final target = File('${dir.path}/${file.path}');
    target.parent.createSync(recursive: true);
    // Keep partial files on transient errors so a 400 MB voice download
    // resumes via HTTP Range instead of restarting from 0 bytes.
    final temp = File('${target.path}.part');

    const maxAttempts = 3;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (shouldCancel?.call() ?? false) throw const VoiceInstallCancelled();
      var existingBytes = temp.existsSync() ? temp.lengthSync() : 0;
      if (file.size > 0 && existingBytes >= file.size) {
        await temp.delete();
        existingBytes = 0;
      }
      final request = http.Request('GET', uri);
      if (existingBytes > 0) {
        request.headers['Range'] = 'bytes=$existingBytes-';
      }
      try {
        final response = await _client
            .send(request)
            .timeout(const Duration(seconds: 60));
        final resuming = existingBytes > 0 && response.statusCode == 206;
        if (response.statusCode != 200 && !resuming) {
          await response.stream.listen((_) {}).cancel();
          if (response.statusCode == 416 && temp.existsSync()) {
            await temp.delete();
            continue;
          }
          throw HttpException(
            'HTTP ${response.statusCode} fetching ${file.path}',
          );
        }
        final sink = temp.openWrite(
          mode: resuming ? FileMode.append : FileMode.write,
        );
        final collector = (!resuming && file.sha256 != null)
            ? AccumulatorSink<Digest>()
            : null;
        final hasher = collector == null
            ? null
            : sha256.startChunkedConversion(collector);
        try {
          await for (final chunk in response.stream.timeout(
            const Duration(seconds: 60),
          )) {
            if (shouldCancel?.call() ?? false) {
              throw const VoiceInstallCancelled();
            }
            sink.add(chunk);
            hasher?.add(chunk);
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        void reject(String reason) {
          if (temp.existsSync()) temp.deleteSync();
          throw HttpException(reason);
        }

        if (file.size > 0 && temp.lengthSync() != file.size) {
          reject(
            'short read for ${file.path}: '
            '${temp.lengthSync()} of ${file.size} bytes',
          );
        }
        if (file.sha256 != null) {
          final String actual;
          if (hasher != null && collector != null) {
            hasher.close();
            actual = collector.events.single.toString();
          } else {
            actual = file.size >= 1024 * 1024
                ? await compute(_sha256FilePath, temp.path)
                : await _sha256FilePath(temp.path);
          }
          if (actual != file.sha256) {
            reject('checksum mismatch for ${file.path}');
          }
        }
        if (target.existsSync()) target.deleteSync();
        temp.renameSync(target.path);
        return;
      } on VoiceInstallCancelled {
        rethrow;
      } on TimeoutException {
        if (attempt + 1 == maxAttempts) rethrow;
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      } on http.ClientException {
        if (attempt + 1 == maxAttempts) rethrow;
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      } on SocketException {
        if (attempt + 1 == maxAttempts) rethrow;
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      }
    }
    throw HttpException(
      'Failed to fetch ${file.path} after $maxAttempts attempts',
    );
  }
}
