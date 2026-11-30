import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Release web builds keep optional reader fonts in the bundle and register
/// a family when selected, so the engine doesn't load every face at startup.
class BundledReaderFonts {
  static const lazy = kIsWeb && bool.fromEnvironment('SEPIA_LAZY_WEB_FONTS');

  static const initialFamilies = {
    'Inter',
    'Merriweather',
    'Roboto',
    'Roboto Mono',
    'MaterialIcons',
    'packages/cupertino_icons/CupertinoIcons',
  };

  static Future<Map<String, List<String>>>? _manifest;
  static final _loads = <String, Future<void>>{};
  static final _registered = <String>{};

  static bool isAvailable(String family) =>
      !lazy || initialFamilies.contains(family) || _registered.contains(family);

  static Future<void> ensureLoaded(String family) async {
    if (isAvailable(family) || family == 'Sistema' || family.isEmpty) return;
    final manifest = await (_manifest ??= _readManifest());
    final assets = manifest[family];
    if (assets == null) return;
    final load = _loads.putIfAbsent(family, () async {
      final loader = FontLoader(family);
      // Resolve every file before registering to avoid partially installing a
      // family if one file is temporarily unavailable.
      final files = await Future.wait(assets.map(rootBundle.load));
      for (final file in files) {
        loader.addFont(Future.value(file));
      }
      await loader.load();
      _registered.add(family);
    });
    try {
      await load;
    } finally {
      if (identical(_loads[family], load)) _loads.remove(family);
    }
  }

  static Future<Map<String, List<String>>> _readManifest() async {
    try {
      final json = jsonDecode(
        await rootBundle.loadString('ReaderFonts.json'),
      ) as Map<String, dynamic>;
      return json.map(
        (family, assets) => MapEntry(family, List<String>.from(assets as List)),
      );
    } catch (_) {
      _manifest = null;
      rethrow;
    }
  }
}
