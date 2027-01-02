import '../../models/app_settings.dart';
import '../../models/reading_voice.dart';
import 'neural_tts_engine.dart';
import 'remote_speech_config.dart';
import 'remote_tts_engine.dart';
import 'system_tts_engine.dart';
import 'tts_engine.dart';
import 'voice_catalog.dart';
import 'voice_store.dart';

String? preferredSpeechLanguage(AppSettings settings) =>
    switch (settings.localeCode) {
      'pt_BR' => 'pt-BR',
      'en' => 'en-US',
      _ => null,
    };

class ReadingVoiceEngines {
  ReadingVoiceEngines({required this.settings, required this.remoteStore});

  final AppSettings Function() settings;
  final RemoteSpeechStore remoteStore;
  final VoiceStore _voiceStore = VoiceStore();

  bool get supportsNeural => _voiceStore.isSupported;

  ReadingVoiceEngine backendFor(ReadingVoice voice) {
    if (voice.engine == ReadingVoiceEngine.neural &&
        (!supportsNeural || resolveVoice(voice.voiceId) == null)) {
      return SystemTtsEngine.isSupportedOnPlatform
          ? ReadingVoiceEngine.system
          : ReadingVoiceEngine.remote;
    }
    if (voice.engine == ReadingVoiceEngine.system &&
        !SystemTtsEngine.isSupportedOnPlatform) {
      if (supportsNeural && resolveVoice(voice.voiceId) != null) {
        return ReadingVoiceEngine.neural;
      }
      return ReadingVoiceEngine.remote;
    }
    return voice.engine;
  }

  Object keyFor(ReadingVoice voice) => switch (backendFor(voice)) {
    ReadingVoiceEngine.system => ReadingVoiceEngine.system,
    ReadingVoiceEngine.neural => (ReadingVoiceEngine.neural, voice.voiceId),
    ReadingVoiceEngine.remote => (
      ReadingVoiceEngine.remote,
      remoteStore.revision,
      settings().syncServerUrl,
      settings().syncToken,
      voice.provider,
      voice.voiceId,
      voice.language,
    ),
  };

  SystemTtsEngine systemEngine() =>
      SystemTtsEngine(preferredLanguage: preferredSpeechLanguage(settings()));

  TtsEngine build(ReadingVoice voice) {
    switch (backendFor(voice)) {
      case ReadingVoiceEngine.system:
        return systemEngine();
      case ReadingVoiceEngine.neural:
        final selected = resolveVoice(voice.voiceId)!;
        return NeuralTtsEngine(
          pack: selected.pack,
          voice: selected.voice,
          store: _voiceStore,
        );
      case ReadingVoiceEngine.remote:
        final global = settings();
        return RemoteTtsEngine(
          loadConfig: () async {
            final config = await remoteStore.load();
            if (voice.voiceId.isEmpty || voice.provider != config.provider) {
              return config;
            }
            return config.withVoice(voice.voiceId, voice.language);
          },
          syncUrl: global.syncServerUrl,
          syncToken: global.syncToken,
        );
    }
  }

  Future<List<TtsVoice>> voicesFor(ReadingVoiceEngine backend) async {
    if (backend == ReadingVoiceEngine.neural) {
      return [
        for (final pack in await _voiceStore.installedPacks())
          for (final voice in pack.voices)
            TtsVoice(
              id: voice.id,
              name: '${pack.label} · ${voice.label}',
              locale: voice.languageLabel,
            ),
      ];
    }
    final engine = build(ReadingVoice(engine: backend));
    try {
      return await engine.availableVoices();
    } finally {
      await engine.release();
    }
  }
}
