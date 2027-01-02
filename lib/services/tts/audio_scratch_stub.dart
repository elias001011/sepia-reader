import 'dart:typed_data';

/// No-op scratch storage for Web builds (where BytesSource runs in memory).
class RemoteAudioScratch {
  Future<void> prepare() async {}

  Future<String?> write(Uint8List bytes, String mimeType) async => null;

  void cleanupCurrent() {}

  Future<void> dispose() async {}
}
