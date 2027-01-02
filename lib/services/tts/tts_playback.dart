import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/library_document.dart';
import '../../widgets/markdown_view.dart';
import '../document_sections.dart';
import 'tts_engine.dart';

enum TtsPlaybackState { idle, preparing, playing, paused }

enum TtsStartResult { playing, empty, failed, cancelled }

/// One thing to say, and where in the document it came from.
class SpokenPiece {
  const SpokenPiece({required this.chunkIndex, required this.text});
  final int chunkIndex;
  final String text;
}

/// Drives listening: turns a chosen chapter into a queue of utterances, feeds
/// them to the engine one at a time, and keeps track of where in the document
/// the voice currently is so the reader can follow along.
///
/// Pause is implemented as "stop after the utterance in flight, and replay it
/// on resume" rather than as a real mid-sentence pause. Platform pause
/// support is inconsistent — Android honours it, the browser's
/// `speechSynthesis.pause()` is unreliable across engines, and a neural
/// backend synthesising ahead of playback has no equivalent at all. Restarting
/// the current sentence behaves the same everywhere and never loses the place.
class TtsPlaybackController extends ChangeNotifier {
  // The field is reassignable (useEngine swaps backends) and private, so it
  // can be neither final nor a named initializing formal.
  // ignore: prefer_initializing_formals
  TtsPlaybackController({required TtsEngine engine}) : _engine = engine;

  TtsEngine _engine;
  TtsPlaybackState _state = TtsPlaybackState.idle;
  List<SpokenPiece> _pieces = const [];
  int _index = 0;
  String? _documentId;
  String? _sectionTitle;
  String? _error;

  /// Guards the playback loop so a rapid stop/start cannot leave two loops
  /// racing to advance the same index.
  int _generation = 0;
  bool _disposed = false;
  Future<void> _transition = Future.value();

  Future<void> _serialize(Future<void> Function() action) {
    final result = _transition.then((_) => action());
    _transition = result.catchError((Object _) {});
    return result;
  }

  Future<void> _interruptEngine() => _serialize(() async {
    try {
      await _engine.stop();
    } catch (error) {
      debugPrint('sepia: engine stop failed: $error');
    }
  });

  Future<void> _releaseEngine() async {
    try {
      await _engine.release();
    } catch (error) {
      debugPrint('sepia: engine release failed: $error');
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool get supportsPitch => _engine.supportsPitch;

  TtsPlaybackState get state => _state;
  bool get isActive => _state != TtsPlaybackState.idle;
  bool get isPlaying => _state == TtsPlaybackState.playing;
  bool get canChangePlayback => isPlaying || _state == TtsPlaybackState.paused;
  String? get sectionTitle => _sectionTitle;
  String? get documentId => _documentId;
  String? get error => _error;
  int get pieceCount => _pieces.length;
  int get pieceIndex => _index;

  /// Chunk the voice is currently reading, so the reader can scroll to it.
  int? get currentChunkIndex =>
      _index < _pieces.length ? _pieces[_index].chunkIndex : null;

  double get progress =>
      _pieces.isEmpty ? 0 : (_index / _pieces.length).clamp(0.0, 1.0);

  /// Swaps the backend (the user picked a different engine in settings).
  Future<void> useEngine(TtsEngine engine) async {
    if (identical(engine, _engine)) return;
    final stopped = stop();
    final swapped = _serialize(() async {
      await _releaseEngine();
      _engine = engine;
    });
    await stopped;
    await swapped;
  }

  /// Builds the queue for [section] of [document] and starts speaking.
  Future<TtsStartResult> start({
    required LibraryDocument document,
    required DocumentSection section,
    required String? voiceId,
    required double rate,
    required double pitch,
    bool startPaused = false,
  }) async {
    if (_disposed) return TtsStartResult.cancelled;
    _error = null;
    final stopped = stop();
    final generation = _generation;
    await stopped;
    if (generation != _generation || _disposed) return TtsStartResult.cancelled;
    _state = TtsPlaybackState.preparing;
    _documentId = document.id;
    _sectionTitle = section.level == 0 ? null : section.title;
    _index = 0;
    _notify();
    if (!_hasSpeakableContent(document, section)) {
      _pieces = const [];
      _state = TtsPlaybackState.idle;
      _notify();
      return TtsStartResult.empty;
    }
    try {
      await _serialize(() async {
        if (generation != _generation) return;
        await _engine.prepare();
        if (generation != _generation) return;
        await _engine.configure(voiceId: voiceId, rate: rate, pitch: pitch);
      });
      if (generation != _generation) return TtsStartResult.cancelled;
      final request = (
        document: document,
        section: section,
        preservePunctuation: _engine.preserveSpeechPunctuation,
        limit: _engine.utteranceLimit,
        coalesceParagraphs: _engine.coalesceShortParagraphs,
      );
      final pieces = !kIsWeb && document.content.length >= 32000
          ? await compute(_buildPieces, request)
          : await _buildPieces(
              request,
              cancelled: () => generation != _generation,
            );
      if (generation != _generation) return TtsStartResult.cancelled;
      _pieces = pieces;

      if (_pieces.isEmpty) {
        _state = TtsPlaybackState.idle;
        _notify();
        return TtsStartResult.empty;
      }
    } catch (error) {
      if (generation != _generation) return TtsStartResult.cancelled;
      _error = '$error';
      _state = TtsPlaybackState.idle;
      _notify();
      return TtsStartResult.failed;
    }
    if (generation != _generation) return TtsStartResult.cancelled;
    _state = startPaused ? TtsPlaybackState.paused : TtsPlaybackState.playing;
    _notify();
    if (!startPaused) unawaited(_run(generation));
    return TtsStartResult.playing;
  }

  /// Cheap emptiness check before booting a neural or remote TTS engine.
  static bool _hasSpeakableContent(
    LibraryDocument document,
    DocumentSection section,
  ) {
    final chunks = chunksForDocument(document);
    final start = section.startChunk.clamp(0, chunks.length);
    final end = section.endChunk.clamp(0, chunks.length);
    if (start >= end) return false;
    final definitions = document.isMarkdown
        ? collectLinkDefinitions(document.content)
        : '';
    for (var i = start; i < end; i++) {
      final spoken = document.isMarkdown
          ? speakableText(chunks[i], linkDefinitions: definitions)
          : chunks[i].trim();
      if (spoken.trim().isNotEmpty) return true;
    }
    return false;
  }

  static Future<List<SpokenPiece>> _buildPieces(
    ({
      LibraryDocument document,
      DocumentSection section,
      bool preservePunctuation,
      int limit,
      bool coalesceParagraphs,
    })
    request, {
    bool Function()? cancelled,
  }) async {
    final document = request.document;
    final section = request.section;
    final chunks = chunksForDocument(document);
    final pieces = <SpokenPiece>[];
    final definitions = document.isMarkdown
        ? collectLinkDefinitions(document.content)
        : '';
    final end = section.endChunk.clamp(0, chunks.length);
    for (var i = section.startChunk.clamp(0, chunks.length); i < end; i++) {
      if (kIsWeb && (i - section.startChunk) % 20 == 0) {
        await Future<void>.delayed(Duration.zero);
        if (cancelled?.call() == true) return const [];
      }
      final spoken = document.isMarkdown
          ? speakableText(chunks[i], linkDefinitions: definitions)
          : chunks[i].trim();
      for (final utterance in utterancesFor(
        spoken,
        preservePunctuation: request.preservePunctuation,
        limit: request.limit,
      )) {
        if (request.coalesceParagraphs &&
            pieces.isNotEmpty &&
            pieces.last.text.length + 2 + utterance.length <= request.limit) {
          final previous = pieces.removeLast();
          pieces.add(
            SpokenPiece(
              chunkIndex: previous.chunkIndex,
              text: '${previous.text}\n\n$utterance',
            ),
          );
        } else {
          pieces.add(SpokenPiece(chunkIndex: i, text: utterance));
        }
      }
    }
    return pieces;
  }

  Future<void> _run(int generation) async {
    while (generation == _generation &&
        _state == TtsPlaybackState.playing &&
        _index < _pieces.length) {
      final piece = _pieces[_index];
      try {
        await _engine.speakWithContext(
          piece.text,
          previousText: _index > 0 ? _pieces[_index - 1].text : null,
          nextText: _index + 1 < _pieces.length
              ? _pieces[_index + 1].text
              : null,
        );
      } catch (error) {
        // An interruption — pause, skip, stop, a new chapter — can make the
        // engine reject the utterance in flight. That is not a failure, and a
        // newer generation is already in charge; bail out like every other
        // transition in this loop.
        if (generation != _generation) return;
        debugPrint('sepia: speaking failed: $error');
        // A real mid-chapter failure: record it first (stop() cannot, and a
        // broken engine's stop() may itself throw), then tear the session
        // down the same way stop() does so the player bar cannot linger
        // showing a dead pause button.
        _error = '$error';
        await stop();
        _notify();
        return;
      }
      // A stop or pause landed while this utterance was in flight: leave the
      // index where it is so resume replays exactly this sentence.
      if (generation != _generation || _state != TtsPlaybackState.playing) {
        return;
      }
      _index++;
      _notify();
      final gap = _engine.utteranceGap;
      if (_index < _pieces.length && gap > Duration.zero) {
        await Future<void>.delayed(gap);
      }
    }
    if (generation != _generation) return;
    if (_index >= _pieces.length) await stop();
  }

  Future<void> pause() async {
    if (_state != TtsPlaybackState.playing) return;
    _state = TtsPlaybackState.paused;
    _generation++;
    _notify();
    await _interruptEngine();
  }

  Future<void> resume() async {
    if (_state != TtsPlaybackState.paused) return;
    final generation = ++_generation;
    _state = TtsPlaybackState.playing;
    _notify();
    await _transition;
    if (generation == _generation) unawaited(_run(generation));
  }

  Future<void> skip(int delta) async {
    if (!canChangePlayback || _pieces.isEmpty) return;
    final target = (_index + delta).clamp(0, _pieces.length - 1);
    if (target == _index) return;
    final generation = ++_generation;
    _index = target;
    _notify();
    await _interruptEngine();
    if (generation == _generation && isPlaying) unawaited(_run(generation));
  }

  /// Apply controls without losing the reading position or unpausing a
  /// paused session. The interrupted utterance restarts with the new values.
  Future<void> reconfigure({
    String? voiceId,
    required double rate,
    required double pitch,
  }) async {
    if (!canChangePlayback) return;
    final generation = ++_generation;
    await _interruptEngine();
    if (generation != _generation) return;
    try {
      await _serialize(() async {
        if (generation != _generation) return;
        await _engine.configure(voiceId: voiceId, rate: rate, pitch: pitch);
      });
      if (generation != _generation) return;
      if (isPlaying) unawaited(_run(generation));
    } catch (error) {
      if (generation != _generation) return;
      _error = '$error';
      await stop();
    }
    _notify();
  }

  /// Jumps playback to whichever utterance starts [chunkIndex].
  Future<void> jumpToChunk(int chunkIndex) async {
    final target = _pieces.indexWhere(
      (piece) => piece.chunkIndex >= chunkIndex,
    );
    if (target == -1) return;
    await skip(target - _index);
  }

  Future<void> stop() async {
    _generation++;
    final wasActive = _state != TtsPlaybackState.idle;
    _state = TtsPlaybackState.idle;
    _index = 0;
    _pieces = const [];
    _documentId = null;
    _sectionTitle = null;
    if (wasActive) _notify();
    await _interruptEngine();
  }

  /// Stops and hands back whatever the engine was holding. The reader calls
  /// this on the way out so an idle document is not keeping a speech backend
  /// (and, for a neural engine, its model) alive in memory.
  Future<void> release() async {
    final stopped = stop();
    final released = _serialize(_releaseEngine);
    await stopped;
    await released;
  }

  @override
  void dispose() {
    _generation++;
    _disposed = true;
    unawaited(_serialize(_releaseEngine));
    super.dispose();
  }
}
