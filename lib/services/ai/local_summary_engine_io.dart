import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/library_document.dart';
import 'gemini_summary_client.dart';
import 'local_model_catalog.dart';
import 'local_summary_types.dart';

/// Serializes local-model generation process-wide.
///
/// Every caller builds its own engine (`createLocalSummaryEngine()` in
/// the summary sheet, the chat sheet and the controller), so an
/// instance lock would lock nothing: a summary and a chat — or chats
/// of two documents — could each load a 1 GB model at the same time
/// and get the app killed for memory. One shared queue means one
/// loaded model at a time, whoever asked; the rest wait their turn.
///
/// A job cancelled while it waits is dropped from the queue without
/// ever running, so it never loads the model just to throw the result
/// away. Cancelling the running job frees its caller at once — even
/// while the model is still loading, which has no cancel of its own —
/// but not the queue slot: the next job only starts once the cancelled
/// one has actually unwound (load finished, engine disposed), so two
/// models are still never resident at once.
@visibleForTesting
class LocalModelGenerationQueue {
  LocalModelGenerationQueue({this.jobTimeout = const Duration(minutes: 60)});

  /// Watchdog for a wedged native call: how long the running job may
  /// go without reporting progress (see [heartbeat]) before it is
  /// declared stuck. Generous on purpose — one part of a long
  /// document on a slow phone legitimately takes minutes, and there
  /// is no progress signal inside one native generation to tell slow
  /// from stuck — but a whole multi-part job is not bounded by it:
  /// each finished part heartbeats and re-arms the watchdog, so only
  /// a part that never comes back poisons the queue.
  final Duration jobTimeout;

  bool _running = false;
  bool _poisoned = false;
  Timer? _watchdog;
  _QueuedGeneration? _runningEntry;
  final List<_QueuedGeneration> _waiting = [];

  /// The running job finished a part: it is slow, not stuck, so the
  /// watchdog starts over. Called from the engine's progress
  /// callbacks; a heartbeat after poisoning changes nothing (the
  /// queue stays refused until restart either way).
  void heartbeat() {
    final entry = _runningEntry;
    if (_poisoned || entry == null || entry.isCompleted) return;
    _watchdog?.cancel();
    _watchdog = Timer(jobTimeout, () => _poison(entry));
  }

  /// True once the watchdog fired. A poisoned queue refuses every
  /// new local job with [SummaryFailure.localStuck] until the app
  /// restarts: the wedged job may still hold a loaded model, and
  /// letting another job load a second one is exactly the memory
  /// blow-up this queue exists to prevent.
  bool get isPoisoned => _poisoned;

  Future<T> run<T>(
    Future<T> Function() job, {
    SummaryCancelToken? cancelToken,
  }) {
    if (_poisoned) {
      return Future<T>.error(const SummaryException(SummaryFailure.localStuck));
    }
    if (cancelToken?.isCancelled ?? false) {
      return Future<T>.error(const SummaryException(SummaryFailure.cancelled));
    }
    final entry = _QueuedGeneration(
      job: () async => await job(),
      cancelToken: cancelToken,
    );
    _waiting.add(entry);
    entry.watchCancellation(() {
      // Still waiting: leave the queue now instead of holding the
      // caller (and a queue slot) until every job ahead finishes.
      if (_waiting.remove(entry)) entry.completeCancelled();
    });
    _pump();
    final result = entry.future.then((value) => value as T);
    if (cancelToken == null) return result;
    // Race the caller against cancellation: during the model load
    // nothing polls the token, so without this the job state stayed
    // "running" for the whole load after the user cancelled. The
    // entry itself keeps its queue slot until it really finishes.
    return Future.any<T>([
      result,
      cancelToken.whenCancelled.then<T>(
        (_) => throw const SummaryException(SummaryFailure.cancelled),
      ),
    ]);
  }

  void _pump() {
    if (_running || _waiting.isEmpty) return;
    final entry = _waiting.removeAt(0);
    entry.stopWatching();
    if (entry.cancelToken?.isCancelled ?? false) {
      entry.completeCancelled();
      _pump();
      return;
    }
    _running = true;
    _runningEntry = entry;
    _watchdog = Timer(jobTimeout, () => _poison(entry));
    unawaited(
      entry.run().whenComplete(() {
        _watchdog?.cancel();
        _watchdog = null;
        _runningEntry = null;
        // The slot frees only when the job really unwound, watchdog
        // or not: a stuck native call may still hold the model.
        _running = false;
        _pump();
      }),
    );
  }

  void _poison(_QueuedGeneration stuck) {
    if (_poisoned || stuck.isCompleted) return;
    _poisoned = true;
    stuck.completeStuck();
    // Waiting jobs will never get a safe slot in this process;
    // fail them now with the same clear error instead of leaving
    // their UI spinning behind a wedged model.
    for (final entry in _waiting) {
      entry.completeStuck();
    }
    _waiting.clear();
  }
}

class _QueuedGeneration {
  _QueuedGeneration({required this.job, required this.cancelToken});

  final Future<Object?> Function() job;
  final SummaryCancelToken? cancelToken;
  final Completer<Object?> _completer = Completer<Object?>();
  Timer? _watcher;

  Future<Object?> get future => _completer.future;

  bool get isCompleted => _completer.isCompleted;

  void watchCancellation(void Function() onCancelledWhileWaiting) {
    if (cancelToken == null) return;
    _watcher = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (cancelToken!.isCancelled) {
        stopWatching();
        onCancelledWhileWaiting();
      }
    });
  }

  void stopWatching() {
    _watcher?.cancel();
    _watcher = null;
  }

  void completeCancelled() {
    stopWatching();
    if (!_completer.isCompleted) {
      _completer.completeError(
        const SummaryException(SummaryFailure.cancelled),
      );
    }
  }

  void completeStuck() {
    stopWatching();
    if (!_completer.isCompleted) {
      _completer.completeError(
        const SummaryException(SummaryFailure.localStuck),
      );
    }
  }

  Future<void> run() async {
    try {
      final result = await job();
      if (!_completer.isCompleted) _completer.complete(result);
    } catch (error, stackTrace) {
      if (!_completer.isCompleted) {
        _completer.completeError(error, stackTrace);
      }
    }
  }
}

/// llama.cpp-backed local summaries. The model file lives in the app
/// support directory, downloaded on demand; the engine is loaded per
/// summary and disposed right after, so a 1 GB model never stays resident
/// while the user is just reading.
class _IoLocalSummaryEngine implements LocalSummaryEngine {
  _IoLocalSummaryEngine({
    http.Client Function()? clientFactory,
    this._supportDirectoryPath,
    LocalModelGenerationQueue? queue,
    this._downloadInactivityTimeout = const Duration(seconds: 60),
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _queue = queue ?? _sharedQueue;

  /// The one queue every engine instance shares; see
  /// [LocalModelGenerationQueue] for why it cannot be per-instance.
  static final LocalModelGenerationQueue _sharedQueue =
      LocalModelGenerationQueue();

  /// Injectable for tests: a fake HTTP client and a temp directory
  /// exercise resume/integrity without a 1.1 GB download.
  final http.Client Function() _clientFactory;
  final Future<String> Function()? _supportDirectoryPath;
  final LocalModelGenerationQueue _queue;

  /// How long the download may go without receiving a single byte
  /// (headers included) before it is declared dead. A stalled
  /// connection otherwise hangs the progress UI forever, and the
  /// cancel button with it.
  final Duration _downloadInactivityTimeout;

  @override
  bool get supported => true;

  Future<File> _modelFile(LocalSummaryModel model) async {
    final dirPath =
        await (_supportDirectoryPath?.call() ??
            getApplicationSupportDirectory().then((dir) => dir.path));
    final models = Directory('$dirPath/ai-models');
    return File('${models.path}/${model.id}.gguf');
  }

  @override
  Future<bool> isInstalled(LocalSummaryModel model) async {
    final file = await _modelFile(model);
    if (!await file.exists()) return false;
    // Size within the same plausible band the download path uses, and
    // really a GGUF: a right-sized error page or a spliced hybrid
    // left at the model path must read as "not installed" (offer the
    // download again), not as a model that fails every load.
    final length = await file.length();
    if (length < model.approxBytes * 0.9 || length > model.approxBytes * 1.1) {
      return false;
    }
    return _hasGgufMagic(file);
  }

  @override
  Future<void> download(
    LocalSummaryModel model, {
    SummaryCancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    final file = await _modelFile(model);
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    // Validators (ETag / Last-Modified) of the response the partial
    // file came from, kept beside it: resuming against a file that
    // changed on the server would splice two different models into
    // one corrupt hybrid.
    final validatorFile = File('${part.path}.validator');
    // Resume a partial download instead of starting a 1.1 GB file over:
    // ask the server for the bytes after what is already on disk.
    var existing = await part.exists() ? await part.length() : 0;
    if (existing > model.approxBytes * 1.1) {
      // Bigger than the model can plausibly be: not a prefix of it.
      await _discardPartial(part, validatorFile);
      existing = 0;
    }
    final client = _clientFactory();
    try {
      // At most one restart from zero per call: a partial that turns
      // out not to be a prefix (416, mismatched range/validator, bad
      // magic) is discarded and fetched fresh; a second surprise is
      // a network failure, not a loop.
      var restarted = false;
      while (true) {
        cancelToken?.throwIfCancelled();
        final stored = existing > 0
            ? await _readValidator(validatorFile)
            : null;
        final request = http.Request('GET', model.downloadUri);
        if (existing > 0) {
          request.headers['Range'] = 'bytes=$existing-';
          // If-Range: send the rest only if the file is still the one
          // the partial came from; otherwise answer 200 with the
          // whole new file, which the code below installs from zero
          // instead of splicing.
          final ifRange = stored?.etag ?? stored?.lastModified;
          if (ifRange != null) request.headers['If-Range'] = ifRange;
        }
        var response = await _send(client, request, cancelToken);
        if (response.statusCode == 416 && existing > 0) {
          // Range beyond the end: the partial file already holds the
          // whole model (the app died between finishing and renaming),
          // or it is not a prefix at all. The Content-Range header
          // carries the real total when the server sends it.
          final total = _contentRange(response.headers['content-range'])?.total;
          await _consume(response.stream, cancelToken: cancelToken);
          final complete =
              (total != null && existing == total) ||
              (total == null && existing >= model.approxBytes * 0.9);
          if (complete && await _hasGgufMagic(part)) {
            cancelToken?.throwIfCancelled();
            await part.rename(file.path);
            await _deleteIfExists(validatorFile);
            onProgress?.call(existing, existing);
            return;
          }
          // Not installable: wrong size, or right size but not a GGUF
          // at all. Discard and fetch fresh.
          await _discardPartial(part, validatorFile);
          existing = 0;
          if (restarted) {
            throw const SummaryException(SummaryFailure.network);
          }
          restarted = true;
          continue;
        }
        final resumed = existing > 0 && response.statusCode == 206;
        if (response.statusCode != 200 && !resumed) {
          await _consume(response.stream, cancelToken: cancelToken);
          throw const SummaryException(SummaryFailure.network);
        }
        if (resumed && !_resumeMatches(response, existing, stored)) {
          // The 206 does not continue our partial: it starts at a
          // different offset, or its validator says the file changed
          // under us (a server ignoring If-Range). Splicing would
          // corrupt the model; start over.
          await _consume(response.stream, cancelToken: cancelToken);
          await _discardPartial(part, validatorFile);
          existing = 0;
          if (restarted) {
            throw const SummaryException(SummaryFailure.network);
          }
          restarted = true;
          continue;
        }
        // The real total when the server states it: Content-Range on a
        // resumed response, Content-Length otherwise. Integrity is
        // checked against this, not only against the catalog estimate,
        // so a truncated stream never installs as a complete model.
        final statedTotal = resumed
            ? _contentRange(response.headers['content-range'])?.total ??
                  (response.contentLength == null
                      ? null
                      : existing + response.contentLength!)
            : response.contentLength;
        final total = statedTotal ?? model.approxBytes;
        // Remember this response's validators before streaming, so an
        // interrupted download can prove its partial's origin next
        // time. A fresh 200 without validators clears any stale ones;
        // a resumed response without them keeps the stored ones, which
        // still describe the file being continued.
        await _writeValidator(
          validatorFile,
          response.headers,
          keepExisting: resumed,
        );
        var received = resumed ? existing : 0;
        final sink = part.openWrite(
          mode: resumed ? FileMode.append : FileMode.write,
        );
        try {
          await _consume(
            response.stream,
            cancelToken: cancelToken,
            onChunk: (chunk) {
              received += chunk.length;
              sink.add(chunk);
              onProgress?.call(received, total);
            },
          );
        } finally {
          await sink.close();
        }
        if (!await _hasGgufMagic(part)) {
          // A 200 that is not a GGUF (an error page, a captive
          // portal, a moved file): keeping it would resume garbage
          // forever. Discard everything and fail honestly.
          await _discardPartial(part, validatorFile);
          throw const SummaryException(SummaryFailure.network);
        }
        if (statedTotal != null && received != statedTotal) {
          // Short (or overlong) against the server's own total: keep
          // the partial file for resume, install nothing.
          throw const SummaryException(SummaryFailure.network);
        }
        if (received < model.approxBytes * 0.9) {
          throw const SummaryException(SummaryFailure.network);
        }
        // A cancel that landed with the last bytes still wins over
        // installing: the partial stays for a later resume.
        cancelToken?.throwIfCancelled();
        await part.rename(file.path);
        await _deleteIfExists(validatorFile);
        return;
      }
    } on SummaryException {
      // Keep the partial file: cancelling or losing the connection
      // resumes from here next time instead of from zero.
      rethrow;
    } catch (_) {
      throw const SummaryException(SummaryFailure.network);
    } finally {
      client.close();
    }
  }

  /// Whether a 206 really continues the partial on disk: it must
  /// start exactly where the partial ends, and when both sides state
  /// a validator they must agree.
  static bool _resumeMatches(
    http.StreamedResponse response,
    int existing,
    ({String? etag, String? lastModified})? stored,
  ) {
    final range = _contentRange(response.headers['content-range']);
    if (range != null) {
      if (range.start != null && range.start != existing) return false;
      if (range.total != null && range.total! < existing) return false;
    }
    final etag = response.headers['etag'];
    if (stored?.etag != null && etag != null && stored!.etag != etag) {
      return false;
    }
    final lastModified = response.headers['last-modified'];
    if (stored?.lastModified != null &&
        lastModified != null &&
        stored!.lastModified != lastModified) {
      return false;
    }
    return true;
  }

  /// Sends [request], but neither a stalled connection nor the cancel
  /// button waits on the socket: inactivity past the timeout fails as
  /// a network error, and cancellation abandons the send (the
  /// caller's `client.close()` tears the connection down).
  Future<http.StreamedResponse> _send(
    http.Client client,
    http.Request request,
    SummaryCancelToken? cancelToken,
  ) {
    final completer = Completer<http.StreamedResponse>();
    var abandoned = false;
    unawaited(
      client
          .send(request)
          .then(
            (response) {
              if (abandoned) {
                unawaited(
                  response.stream.drain<void>().then((_) {}, onError: (_) {}),
                );
              } else if (!completer.isCompleted) {
                completer.complete(response);
              }
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!abandoned && !completer.isCompleted) {
                completer.completeError(error, stackTrace);
              }
            },
          ),
    );
    final inactivity = Timer(_downloadInactivityTimeout, () {
      abandoned = true;
      if (!completer.isCompleted) {
        completer.completeError(const SummaryException(SummaryFailure.network));
      }
    });
    final watcher = cancelToken == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 150), (_) {
            if (cancelToken.isCancelled) {
              abandoned = true;
              if (!completer.isCompleted) {
                completer.completeError(
                  const SummaryException(SummaryFailure.cancelled),
                );
              }
            }
          });
    return completer.future.whenComplete(() {
      inactivity.cancel();
      watcher?.cancel();
    });
  }

  /// Consumes a response body with an inactivity timeout and prompt
  /// cancellation. A plain `await for` over a stalled stream never
  /// returns, so neither the timeout nor the cancel button could
  /// ever fire; here both complete the future and cancel the
  /// subscription instead.
  Future<void> _consume(
    Stream<List<int>> stream, {
    SummaryCancelToken? cancelToken,
    void Function(List<int> chunk)? onChunk,
  }) async {
    final completer = Completer<void>();
    var finished = false;
    void fail(SummaryFailure failure) {
      if (finished) return;
      finished = true;
      completer.completeError(SummaryException(failure));
    }

    Timer? inactivity;
    void armInactivity() {
      inactivity?.cancel();
      inactivity = Timer(
        _downloadInactivityTimeout,
        () => fail(SummaryFailure.network),
      );
    }

    armInactivity();
    final watcher = cancelToken == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 150), (_) {
            if (cancelToken.isCancelled) fail(SummaryFailure.cancelled);
          });
    final subscription = stream.listen(
      (chunk) {
        if (finished) return;
        armInactivity();
        try {
          onChunk?.call(chunk);
        } catch (_) {
          // A failing sink (disk full) must fail the download, not
          // escape as an uncaught async error.
          fail(SummaryFailure.network);
        }
      },
      onError: (_) => fail(SummaryFailure.network),
      onDone: () {
        if (finished) return;
        finished = true;
        completer.complete();
      },
      cancelOnError: true,
    );
    try {
      await completer.future;
    } finally {
      inactivity?.cancel();
      watcher?.cancel();
      // Do not let a wedged subscription hold the cancel hostage.
      await subscription.cancel().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
    }
  }

  static Future<void> _deleteIfExists(File file) async {
    if (await file.exists()) await file.delete();
  }

  static Future<void> _discardPartial(File part, File validatorFile) async {
    await _deleteIfExists(part);
    await _deleteIfExists(validatorFile);
  }

  /// GGUF files start with the literal magic `GGUF`. Anything else is
  /// not a model, whatever the status code and size claimed.
  static Future<bool> _hasGgufMagic(File file) async {
    try {
      final raf = await file.open();
      try {
        final head = await raf.read(4);
        return head.length == 4 &&
            head[0] == 0x47 && // G
            head[1] == 0x47 && // G
            head[2] == 0x55 && // U
            head[3] == 0x46; // F
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  static Future<({String? etag, String? lastModified})?> _readValidator(
    File validatorFile,
  ) async {
    try {
      if (!await validatorFile.exists()) return null;
      String? etag;
      String? lastModified;
      for (final line in await validatorFile.readAsLines()) {
        if (line.startsWith('etag:')) etag = line.substring(5).trim();
        if (line.startsWith('last-modified:')) {
          lastModified = line.substring(14).trim();
        }
      }
      if ((etag == null || etag.isEmpty) &&
          (lastModified == null || lastModified.isEmpty)) {
        return null;
      }
      return (
        etag: etag == null || etag.isEmpty ? null : etag,
        lastModified: lastModified == null || lastModified.isEmpty
            ? null
            : lastModified,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeValidator(
    File validatorFile,
    Map<String, String> headers, {
    bool keepExisting = false,
  }) async {
    final etag = headers['etag'];
    final lastModified = headers['last-modified'];
    try {
      if (etag == null && lastModified == null) {
        if (!keepExisting) await _deleteIfExists(validatorFile);
        return;
      }
      await validatorFile.writeAsString(
        [
          if (etag != null) 'etag:$etag',
          if (lastModified != null) 'last-modified:$lastModified',
        ].join('\n'),
      );
    } catch (_) {
      // Validators are a resume optimization guard, not the download
      // itself; failing to record one must not fail a good download.
      // The Content-Range start check still applies next time.
    }
  }

  /// Parsed `Content-Range`: `bytes start-end/total`, or
  /// `bytes */total` on a 416 (start/end absent). Null when the
  /// header is absent or unparseable; total is null for `*`.
  static ({int? start, int? end, int? total})? _contentRange(String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes\s+(?:(\d+)-(\d+)|\*)/(\d+|\*)')
        .firstMatch(header.trim());
    if (match == null) return null;
    return (
      start: match.group(1) == null ? null : int.tryParse(match.group(1)!),
      end: match.group(2) == null ? null : int.tryParse(match.group(2)!),
      total: match.group(3) == '*' ? null : int.tryParse(match.group(3)!),
    );
  }

  @override
  Future<void> delete(LocalSummaryModel model) async {
    final file = await _modelFile(model);
    await _deleteIfExists(file);
    final part = File('${file.path}.part');
    await _discardPartial(part, File('${part.path}.validator'));
  }

  Future<LlamaEngine> _load(LocalSummaryModel model) async {
    if (!await isInstalled(model)) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    final file = await _modelFile(model);
    try {
      return await LlamaEngine.load(
        LlamaModel(ModelSource.path(file.path)),
        params: const ModelParams(contextSize: 8192),
      );
    } catch (_) {
      throw const SummaryException(SummaryFailure.provider);
    }
  }

  Future<String> _generateOne(
    LlamaEngine engine,
    String prompt,
    SummaryCancelToken? cancelToken,
  ) async {
    cancelToken?.throwIfCancelled();
    final task = engine.createTask(
      [LlamaChatMessage.fromText(role: LlamaChatRole.user, text: prompt)],
      params: const GenerationParams(
        maxTokens: 700,
        temp: 0.2,
        topK: 50,
        penalty: 1.1,
      ),
      enableThinking: false,
    );
    // Poll the cancel token: only the cancel button stops a long
    // on-device generation, and it must stop the work, not just
    // discard its result.
    final watcher = Timer.periodic(const Duration(milliseconds: 300), (timer) {
      if (cancelToken?.isCancelled ?? false) {
        task.cancel();
        timer.cancel();
      }
    });
    try {
      final completion = await task.done;
      cancelToken?.throwIfCancelled();
      final text = completion.result?.text.trim() ?? '';
      if (text.isEmpty) {
        throw const SummaryException(SummaryFailure.emptyResult);
      }
      return text;
    } on SummaryException {
      rethrow;
    } catch (_) {
      throw const SummaryException(SummaryFailure.provider);
    } finally {
      watcher.cancel();
    }
  }

  @override
  Future<List<String>> generateTexts({
    required LocalSummaryModel model,
    required List<String> prompts,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) {
    // Queued process-wide: never two loaded models at once, and a
    // cancel while waiting drops the job before any load.
    return _queue.run(() async {
      cancelToken?.throwIfCancelled();
      final engine = await _load(model);
      try {
        cancelToken?.throwIfCancelled();
        final answers = <String>[];
        for (var i = 0; i < prompts.length; i++) {
          onProgress?.call(i, prompts.length);
          answers.add(await _generateOne(engine, prompts[i], cancelToken));
          // A finished prompt is progress: re-arm the queue watchdog
          // so only a wedged native call, not a long job, poisons it.
          _queue.heartbeat();
          onProgress?.call(i + 1, prompts.length);
        }
        return answers;
      } finally {
        await engine.dispose();
      }
    }, cancelToken: cancelToken);
  }

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) {
    return _queue.run(() async {
      cancelToken?.throwIfCancelled();
      final engine = await _load(model);
      try {
        cancelToken?.throwIfCancelled();
        return await summarizeInParts(
          document,
          localeTag: localeTag,
          chunkChars: model.chunkChars,
          onProgress: (done, total) {
            // Each finished part re-arms the queue watchdog (see
            // generateTexts).
            _queue.heartbeat();
            onProgress?.call(done, total);
          },
          generate: (prompt) => _generateOne(engine, prompt, cancelToken),
        );
      } finally {
        await engine.dispose();
      }
    }, cancelToken: cancelToken);
  }
}

LocalSummaryEngine createLocalSummaryEngine() => _IoLocalSummaryEngine();

/// Test seam for the download path (resume, 416, integrity) with a
/// fake HTTP client and a temporary support directory.
@visibleForTesting
LocalSummaryEngine createLocalSummaryEngineForTest({
  required http.Client Function() clientFactory,
  required Future<String> Function() supportDirectoryPath,
  LocalModelGenerationQueue? queue,
  Duration downloadInactivityTimeout = const Duration(seconds: 60),
}) => _IoLocalSummaryEngine(
  clientFactory: clientFactory,
  supportDirectoryPath: supportDirectoryPath,
  queue: queue,
  downloadInactivityTimeout: downloadInactivityTimeout,
);
