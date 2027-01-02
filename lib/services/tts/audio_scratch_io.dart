import 'dart:io';

import 'package:flutter/foundation.dart';

/// Managed scratch directory for desktop/iOS remote audio playback so
/// audioplayers' BytesSource does not leak uncleaned temp files in /tmp.
class RemoteAudioScratch {
  Directory? _dir;
  File? _currentFile;
  int _counter = 0;

  bool get _needsScratchFile =>
      !kIsWeb && defaultTargetPlatform != TargetPlatform.android;

  Future<void> prepare() async {
    if (_needsScratchFile && _dir == null) {
      _dir = await Directory.systemTemp.createTemp('sepia-remote-tts-');
    }
  }

  Future<String?> write(Uint8List bytes, String mimeType) async {
    final dir = _dir;
    if (dir == null) return null;
    cleanupCurrent();
    final ext = mimeType == 'audio/wav' ? 'wav' : 'mp3';
    final file = File('${dir.path}/${_counter++}.$ext');
    await file.writeAsBytes(bytes, flush: true);
    _currentFile = file;
    return file.path;
  }

  void cleanupCurrent() {
    final file = _currentFile;
    _currentFile = null;
    if (file == null) return;
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  Future<void> dispose() async {
    cleanupCurrent();
    final dir = _dir;
    _dir = null;
    if (dir != null) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
  }
}
