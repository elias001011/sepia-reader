import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Version of the Gemini consent text the user agreed to.
///
/// Version 1 covered only sending a document to Google to summarize it.
/// Version 2 also covers the document chat: the document (or its saved
/// summary), summaries of other documents the user attaches as extra
/// context, the conversation history, a referenced passage and the
/// question itself — including the automatic re-ask after attaching
/// context. Version 3 also covers Gemini's context cache: for a chat
/// question with the full document, the document may be held in
/// Google's cache for up to an hour so repeat questions reuse it
/// instead of re-uploading — a different retention than a one-shot
/// request, so it needs its own agreement. Consent given to an older
/// text does not carry over to a wider scope: a saved version below
/// this one loads fine, but Gemini stays not-ready until the user
/// accepts the current text in settings.
const currentGeminiConsentVersion = 3;

/// Device-only AI configuration. Never included in AppSettings, exports or
/// sync, following the RemoteSpeechStore pattern: the API key belongs to
/// this device, not to the shared library.
class AiSummaryConfig {
  const AiSummaryConfig({
    this.mode = AiSummaryMode.off,
    this.geminiApiKey = '',
    this.geminiModel = defaultGeminiSummaryModel,
    this.geminiConsentVersion = 0,
    this.localModelId = defaultLocalSummaryModelId,
  });

  final AiSummaryMode mode;
  final String geminiApiKey;
  final String geminiModel;

  /// Which consent text the user accepted; 0 means never. See
  /// [currentGeminiConsentVersion]: an older version is an honest record
  /// of what was agreed then, not permission for today's wider scope.
  final int geminiConsentVersion;

  /// Explicit agreement to the current consent text. No current consent,
  /// no request — even with a key saved and an older consent on record.
  bool get geminiConsent => geminiConsentVersion >= currentGeminiConsentVersion;

  /// The user consented to an older, narrower text and must accept the
  /// current one before Gemini works again.
  bool get geminiConsentNeedsRenewal =>
      geminiConsentVersion > 0 && !geminiConsent;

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
    int? geminiConsentVersion,
    String? localModelId,
  }) => AiSummaryConfig(
    mode: mode ?? this.mode,
    geminiApiKey: geminiApiKey ?? this.geminiApiKey,
    geminiModel: geminiModel ?? this.geminiModel,
    // Granting consent always means the current text; revoking clears
    // the record entirely rather than leaving a stale version behind.
    geminiConsentVersion:
        geminiConsentVersion ??
        (geminiConsent == null
            ? this.geminiConsentVersion
            : geminiConsent
            ? currentGeminiConsentVersion
            : 0),
    localModelId: localModelId ?? this.localModelId,
  );

  Map<String, Object> toJson() => {
    'mode': mode.name,
    'geminiApiKey': geminiApiKey,
    'geminiModel': geminiModel,
    // The bool stays for older builds reading this config: it only ever
    // says true for consent to the current text, so a downgrade cannot
    // resurrect an old consent as if it covered the chat.
    'geminiConsent': geminiConsent,
    'geminiConsentVersion': geminiConsentVersion,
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
        // A config saved before consent was versioned only has the
        // bool: that was version 1 (summary only), never the current
        // text, so it loads as a renewal pending instead of silently
        // widening what the user agreed to.
        geminiConsentVersion: switch (json['geminiConsentVersion']) {
          final int version => version,
          _ => json['geminiConsent'] == true ? 1 : 0,
        },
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
  static const _prefsKey = 'sepia.ai-summary-prefs.v1';
  AiSummaryConfig? _cached;

  /// Whether a configuration was ever stored (or explicitly saved /
  /// cleared this session), as opposed to the never-configured
  /// default. The send guard in the controller uses it to tell
  /// "the user revoked/changed the stored config mid-job" apart
  /// from "there is no stored config to compare against".
  bool _hasStoredConfig = false;
  bool get hasStoredConfig => _hasStoredConfig;

  Future<AiSummaryConfig> load() async {
    if (_cached != null) return _cached!;
    // Browser credentials last only for this session; they never enter
    // localStorage.
    if (kIsWeb) return _cached = const AiSummaryConfig();
    String? raw;
    try {
      raw = await _storage.read(key: _key);
    } catch (_) {
      // On minimal Linux desktops without an unlocked libsecret keyring,
      // fall back to non-secret preferences so keyless Local AI still works.
      raw = null;
    }
    String? prefsRaw;
    try {
      final prefs = await SharedPreferences.getInstance();
      prefsRaw = prefs.getString(_prefsKey);
    } catch (_) {
      prefsRaw = null;
    }
    // A save that landed while this read was in flight is newer
    // than whatever the read found: never let the stale read
    // overwrite its cache (a revocation would silently un-revoke).
    if (_cached != null) return _cached!;
    if (raw == null && prefsRaw == null) {
      return _cached = const AiSummaryConfig();
    }
    _hasStoredConfig = true;
    final merged = <String, dynamic>{};
    if (raw != null) {
      try {
        merged.addAll(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {}
    }
    if (prefsRaw != null) {
      try {
        final prefsMap = Map<String, dynamic>.from(jsonDecode(prefsRaw) as Map)
          ..remove('geminiApiKey');
        // Non-secret prefs are authoritative over a possibly stale keyring.
        merged.addAll(prefsMap);
      } catch (_) {}
    }
    if (merged.isEmpty) {
      return _cached = const AiSummaryConfig();
    }
    try {
      return _cached = AiSummaryConfig.fromJson(merged);
    } catch (_) {
      return _cached = const AiSummaryConfig();
    }
  }

  Future<void> save(AiSummaryConfig config) async {
    // The cache moves before the storage write, not after: the
    // send guard revalidates through [load] before every Gemini
    // request, and a revocation (or a key/mode change) whose write
    // is still in flight must already stop the next send.
    _cached = config;
    _hasStoredConfig = true;
    if (!kIsWeb) {
      // Non-secret preferences live in SharedPreferences so Local AI mode
      // remains usable even if the Linux libsecret keyring is unavailable.
      final nonSecret = Map<String, Object>.from(config.toJson())
        ..remove('geminiApiKey');
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsKey, jsonEncode(nonSecret));
      } catch (_) {}
      try {
        await _storage.write(key: _key, value: jsonEncode(config.toJson()));
      } catch (_) {
        // Only fail when the user actually asked to persist a Gemini API key.
        if (config.geminiApiKey.trim().isNotEmpty ||
            config.mode == AiSummaryMode.gemini) {
          rethrow;
        }
      }
    }
  }

  Future<void> clear() async {
    // Same order as [save]: cleared means cleared for the next
    // send, even while the delete is still in flight.
    _cached = const AiSummaryConfig();
    _hasStoredConfig = true;
    if (!kIsWeb) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_prefsKey);
      } catch (_) {}
      try {
        await _storage.delete(key: _key);
      } catch (_) {}
    }
  }
}
