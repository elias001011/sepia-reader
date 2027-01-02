import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'audio_scratch.dart';
import 'remote_speech_client.dart';
import 'remote_speech_config.dart';
import 'speech_audio_buffer.dart';
import 'tts_engine.dart';

abstract class RemoteAudioOutput {
  Stream<void> get completed;
  Future<void> prepare();
  Future<void> play(SpeechRecording audio);
  Future<void> stop();
  Future<void> dispose();
}

class _DeviceRemoteOutput implements RemoteAudioOutput {
  final _player = AudioPlayer();
  final _completed = StreamController<void>.broadcast();
  StreamSubscription<void>? _completeSub;
  StreamSubscription<PlayerState>? _stateSub;
  final _scratch = RemoteAudioScratch();
  bool _playing = false;

  @override
  Stream<void> get completed => _completed.stream;

  @override
  Future<void> prepare() async {
    await _player.setReleaseMode(ReleaseMode.stop);
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      await _player.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            isSpeakerphoneOn: false,
            stayAwake: false,
            contentType: AndroidContentType.speech,
            usageType: AndroidUsageType.media,
            audioFocus: AndroidAudioFocus.gain,
          ),
        ),
      );
    }
    await _scratch.prepare();
    _completeSub ??= _player.onPlayerComplete.listen((_) {
      _playing = false;
      _scratch.cleanupCurrent();
      if (!_completed.isClosed) _completed.add(null);
    });
    _stateSub ??= _player.onPlayerStateChanged.listen((state) {
      if (state == PlayerState.playing) {
        _playing = true;
      } else if (_playing &&
          (state == PlayerState.stopped || state == PlayerState.disposed)) {
        _playing = false;
        if (!_completed.isClosed) _completed.add(null);
      }
    });
  }

  @override
  Future<void> play(SpeechRecording audio) async {
    _playing = true;
    final path = await _scratch.write(audio.bytes, audio.mimeType);
    if (path != null) {
      await _player.play(DeviceFileSource(path, mimeType: audio.mimeType));
      return;
    }
    await _player.play(BytesSource(audio.bytes, mimeType: audio.mimeType));
  }

  @override
  Future<void> stop() {
    _playing = false;
    return _player.stop();
  }

  @override
  Future<void> dispose() async {
    _playing = false;
    await _completeSub?.cancel();
    await _stateSub?.cancel();
    _completeSub = null;
    _stateSub = null;
    await _completed.close();
    await _player.dispose();
    await _scratch.dispose();
  }
}

class RemoteTtsEngine extends TtsEngine {
  RemoteTtsEngine({
    required this.loadConfig,
    this.syncUrl = '',
    this.syncToken = '',
    RemoteAudioOutput? output,
    this.clientFactory,
  }) : _outputFactory = (() => output ?? _DeviceRemoteOutput());
  final Future<RemoteSpeechConfig> Function() loadConfig;
  final String syncUrl, syncToken;
  final RemoteAudioOutput Function() _outputFactory;
  final RemoteSpeechClient Function(RemoteSpeechConfig)? clientFactory;
  RemoteAudioOutput? _output;
  RemoteSpeechClient? _client;
  RemoteSpeechConfig? _config;
  StreamSubscription<void>? _completion;
  Future<void>? _preparing, _releasing;
  Future<void> _operations = Future.value();
  Completer<void>? _playback, _abort;
  int _epoch = 0;
  double _rate = 1;
  final Map<String, ({String? previous, String? next})> _pendingContext = {};
  late final _audio = SpeechAudioBuffer<SpeechRecording>(
    render: _render,
    discard: (_) {},
  );

  @override
  String get label => 'remote';
  @override
  bool get supportsPitch => false;
  @override
  bool get preserveSpeechPunctuation => true;

  /// Cloud APIs (ElevenLabs/Azure) produce far more consistent voice and
  /// character prosody when short dialogue paragraphs are grouped into larger
  /// blocks instead of sent as isolated 40-char turns.
  @override
  bool get coalesceShortParagraphs => _config?.provider != 'sepia';

  @override
  int get utteranceLimit => _config?.provider == 'sepia' ? 600 : 1400;

  /// Playback resolves on the player completion event. A fixed gap after
  /// that started the next sentence late instead of when the audio ended.
  @override
  Duration get utteranceGap => Duration.zero;
  @override
  Future<bool> isAvailable() async => true;

  Future<void> _serialize(Future<void> Function() operation) {
    final future = _operations.then((_) => operation());
    _operations = future.catchError((Object _) {});
    return future;
  }

  Future<RemoteSpeechClient> _prepareClient() async {
    final existing = _client;
    if (existing != null) return existing;
    final config = await loadConfig();
    final client =
        clientFactory?.call(config) ??
        RemoteSpeechClient(config, syncUrl: syncUrl, syncToken: syncToken);
    try {
      client.validate();
    } catch (_) {
      client.close();
      rethrow;
    }
    _config = config;
    _client = client;
    return client;
  }

  @override
  Future<void> prepare() async {
    await _releasing;
    return _preparing ??= _prepare().whenComplete(() => _preparing = null);
  }

  Future<void> _prepare() async {
    await _prepareClient();
    if (_output != null) return;
    final output = _outputFactory();
    try {
      await output.prepare();
    } catch (_) {
      await output.dispose();
      rethrow;
    }
    _output = output;
    _completion = output.completed.listen((_) {
      final playback = _playback;
      _playback = null;
      if (playback != null && !playback.isCompleted) playback.complete();
    });
  }

  @override
  Future<List<TtsVoice>> availableVoices() async {
    final client = await _prepareClient();
    return client.voices();
  }

  @override
  Future<void> configure({
    String? voiceId,
    required double rate,
    required double pitch,
  }) async {
    final next = rate.clamp(.5, 2.0);
    if (_rate != next) {
      await stop();
      _rate = next;
    }
  }

  Future<SpeechRecording> _render(String text) async {
    final client = _client;
    if (client == null) {
      throw const RemoteSpeechException('unavailable');
    }
    final context = _pendingContext.remove(text);
    final abort = _abort = Completer<void>();
    try {
      return await client.synthesize(
        text,
        _rate,
        abort: abort.future,
        previousText: context?.previous,
        nextText: context?.next,
      );
    } finally {
      if (identical(_abort, abort)) _abort = null;
    }
  }

  @override
  Future<void> prime(String text) async {
    if (_config?.prefetch != true) return;
    try {
      await _audio.obtain(text, ahead: true);
    } catch (_) {
      /* report only if current */
    }
  }

  @override
  Future<void> speak(String text) => speakWithLookAhead(text, null);

  @override
  Future<void> speakWithLookAhead(String text, String? nextText) =>
      speakWithContext(text, nextText: nextText);

  @override
  Future<void> speakWithContext(
    String text, {
    String? previousText,
    String? nextText,
  }) async {
    if (text.trim().isEmpty) return;
    final epoch = _epoch;
    await prepare();
    if (epoch != _epoch) return;
    if (previousText != null || nextText != null) {
      _pendingContext[text] = (previous: previousText, next: nextText);
    }
    SpeechRecording? audio;
    try {
      audio = await _audio.obtain(text);
      if (audio == null && epoch == _epoch) {
        if (previousText != null || nextText != null) {
          _pendingContext[text] = (previous: previousText, next: nextText);
        }
        audio = await _audio.obtain(text);
      }
    } finally {
      // Remove even on cache hits (primed audio) so _pendingContext never grows.
      _pendingContext.remove(text);
    }
    if (epoch != _epoch || audio == null) return;
    final playback = Completer<void>();
    await _serialize(() async {
      if (epoch != _epoch) return;
      _playback = playback;
      await _output!.play(audio!);
      if (epoch == _epoch && nextText != null) {
        _pendingContext[nextText] = (previous: text, next: null);
        unawaitedPrime(nextText);
      }
    });
    if (epoch != _epoch) return;
    final maxSeconds = (20 + (text.length / (_rate * 6)).ceil()).clamp(30, 240);
    try {
      await playback.future.timeout(Duration(seconds: maxSeconds));
    } on TimeoutException {
      if (epoch == _epoch) {
        await stop();
        throw const RemoteSpeechException('playback-timeout');
      }
    }
  }

  @override
  Future<void> stop() {
    _epoch++;
    _pendingContext.clear();
    _client?.resetContinuity();
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
    _audio.clear();
    return _serialize(() async {
      try {
        await _output?.stop();
      } finally {
        final playback = _playback;
        _playback = null;
        if (playback != null && !playback.isCompleted) playback.complete();
      }
    });
  }

  @override
  Future<void> release() =>
      _releasing ??= _release().whenComplete(() => _releasing = null);
  Future<void> _release() async {
    try {
      await stop();
    } catch (error) {
      debugPrint('sepia: could not stop remote audio output: $error');
    }
    try {
      await _preparing;
    } catch (_) {
      /* clean failed preparation too */
    }
    await _completion?.cancel();
    _completion = null;
    try {
      await _output?.dispose();
    } finally {
      _output = null;
      _client?.close();
      _client = null;
      _config = null;
    }
  }
}
