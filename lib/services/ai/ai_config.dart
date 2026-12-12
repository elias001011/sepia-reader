import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where document summaries are generated: nowhere, on this device with a
/// downloaded model, or at Google with the user's own Gemini key. The Lite
/// build never offers `local` — it must not gain the runtime's size.
enum AiSummaryMode { off, local, gemini }

/// The Flash-Lite stable release current when this shipped. Pinned instead
/// of a moving `latest` alias so behaviour and cost never change under the
/// user without an app update; the field stays editable in settings.
const defaultGeminiSummaryModel = 'gemini-3.5-flash-lite';

/// Liquid LFM3-1.7B, the main on-device option.
const defaultLocalSummaryModelId = 'lfm3-1.7b-q4km';

/// Device-only AI configuration. Never included in AppSettings, exports or
/// sync, following the RemoteSpeechStore pattern: the API key belongs to
/// this device, not to the shared library.
class AiSummaryConfig {
  const AiSummaryConfig({
    this.mode = AiSummaryMode.off,
    this.geminiApiKey = '',
    this.geminiModel = defaultGeminiSummaryModel,
    this.geminiConsent = false,
    this.localModelId = defaultLocalSummaryModelId,
  });

  final AiSummaryMode mode;
  final String geminiApiKey;
  final String geminiModel;

  /// Explicit agreement that a document's content is sent to Google when a
  /// summary is generated. No consent, no request — even with a key saved.
  final bool geminiConsent;

  /// Chosen on-device model, by catalog id.
  final String localModelId;

  bool get geminiReady =>
      mode == AiSummaryMode.gemini &&
      geminiApiKey.trim().isNotEmpty &&
      geminiConsent;

  AiSummaryConfig copyWith({
    AiSummaryMode? mode,
    String? geminiApiKey,
    String? geminiModel,
    bool? geminiConsent,
    String? localModelId,
  }) => AiSummaryConfig(
    mode: mode ?? this.mode,
    geminiApiKey: geminiApiKey ?? this.geminiApiKey,
    geminiModel: geminiModel ?? this.geminiModel,
    geminiConsent: geminiConsent ?? this.geminiConsent,
    localModelId: localModelId ?? this.localModelId,
  );

  Map<String, Object> toJson() => {
    'mode': mode.name,
    'geminiApiKey': geminiApiKey,
    'geminiModel': geminiModel,
    'geminiConsent': geminiConsent,
    'localModelId': localModelId,
  };

  factory AiSummaryConfig.fromJson(Map<String, dynamic> json) =>
      AiSummaryConfig(
        mode: AiSummaryMode.values.firstWhere(
          (mode) => mode.name == json['mode'],
          orElse: () => AiSummaryMode.off,
        ),
        geminiApiKey: json['geminiApiKey'] as String? ?? '',
        geminiModel: (json['geminiModel'] as String?)?.trim().isNotEmpty == true
            ? json['geminiModel'] as String
            : defaultGeminiSummaryModel,
        geminiConsent: json['geminiConsent'] == true,
        localModelId:
            (json['localModelId'] as String?)?.trim().isNotEmpty == true
            ? json['localModelId'] as String
            : defaultLocalSummaryModelId,
      );
}

class AiSummaryConfigStore {
  AiSummaryConfigStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(storageNamespace: 'sepia_ai_summary'),
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );
  final FlutterSecureStorage _storage;
  static const _key = 'sepia.ai-summary.v1';
  AiSummaryConfig? _cached;

  Future<AiSummaryConfig> load() async {
    if (_cached != null) return _cached!;
    // Browser credentials last only for this session; they never enter
    // localStorage.
    if (kIsWeb) return _cached = const AiSummaryConfig();
    final raw = await _storage.read(key: _key);
    if (raw == null) return _cached = const AiSummaryConfig();
    try {
      return _cached = AiSummaryConfig.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return _cached = const AiSummaryConfig();
    }
  }

  Future<void> save(AiSummaryConfig config) async {
    if (!kIsWeb) {
      await _storage.write(key: _key, value: jsonEncode(config.toJson()));
    }
    _cached = config;
  }

  Future<void> clear() async {
    if (!kIsWeb) await _storage.delete(key: _key);
    _cached = const AiSummaryConfig();
  }
}
