import 'app_settings.dart';

enum ReadingVoiceEngine { system, neural, remote }

/// Per-document preferences on this device. Voice identifiers can be specific
/// to the OS or remote provider, so they stay out of synced document data.
class ReadingVoice {
  const ReadingVoice({
    required this.engine,
    this.voiceId = '',
    this.language = '',
    this.provider = '',
    this.rate = 1,
    this.pitch = 1,
  });

  factory ReadingVoice.fromGlobal(AppSettings settings) {
    final engine = ReadingVoiceEngine.values.firstWhere(
      (choice) => choice.name == settings.ttsEngine,
      orElse: () => ReadingVoiceEngine.system,
    );
    return ReadingVoice(
      engine: engine,
      voiceId: switch (engine) {
        ReadingVoiceEngine.system => settings.ttsVoiceId,
        ReadingVoiceEngine.neural => settings.ttsNeuralVoiceId,
        ReadingVoiceEngine.remote => '',
      },
      rate: settings.ttsRate,
      pitch: settings.ttsPitch,
    );
  }

  final ReadingVoiceEngine engine;
  final String voiceId, language, provider;
  final double rate, pitch;

  String? get systemVoice =>
      engine == ReadingVoiceEngine.system && voiceId.isNotEmpty
      ? voiceId
      : null;

  ReadingVoice copyWith({
    ReadingVoiceEngine? engine,
    String? voiceId,
    String? language,
    String? provider,
    double? rate,
    double? pitch,
  }) => ReadingVoice(
    engine: engine ?? this.engine,
    voiceId: voiceId ?? this.voiceId,
    language: language ?? this.language,
    provider: provider ?? this.provider,
    rate: rate ?? this.rate,
    pitch: pitch ?? this.pitch,
  );

  Map<String, Object> toJson() => {
    'engine': engine.name,
    'voiceId': voiceId,
    'language': language,
    'provider': provider,
    'rate': rate,
    'pitch': pitch,
  };

  factory ReadingVoice.fromJson(Map<String, dynamic> json) => ReadingVoice(
    engine: ReadingVoiceEngine.values.byName(json['engine'] as String),
    voiceId: json['voiceId'] as String? ?? '',
    language: json['language'] as String? ?? '',
    provider: json['provider'] as String? ?? '',
    rate: _scale(json['rate']),
    pitch: _scale(json['pitch']),
  );

  static double _scale(Object? value) =>
      value is num && value.isFinite ? value.toDouble().clamp(.5, 2) : 1;
}
