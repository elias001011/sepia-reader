import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'gemini_summary_client.dart';
import 'local_model_catalog.dart';
import 'local_summary_engine.dart';

enum LocalModelDownloadState { queued, running, failed }

/// One local summary model being fetched.
class LocalModelDownloadJob {
  LocalModelDownloadJob(this.model);

  final LocalSummaryModel model;
  LocalModelDownloadState state = LocalModelDownloadState.queued;
  int receivedBytes = 0;
  int totalBytes = 0;
  SummaryCancelToken cancelToken = SummaryCancelToken();

  double get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0, 1) : 0;
}

/// Owns every local-model download in the app, mirroring
/// VoiceDownloadManager: it lives above the settings sheet, so closing
/// the sheet leaves a 1.1 GB download running with its progress and
/// cancel intact, and downloads run one at a time instead of racing.
class LocalModelDownloadManager extends ChangeNotifier {
  LocalModelDownloadManager({LocalSummaryEngine? engine})
    : engine = engine ?? createLocalSummaryEngine();

  final LocalSummaryEngine engine;
  final Map<String, LocalModelDownloadJob> _jobs = {};
  final Queue<String> _queue = Queue();
  final Set<String> _installed = {};
  bool _draining = false;
  bool _loadedInstalled = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  bool get isSupported => engine.supported;

  LocalModelDownloadJob? jobFor(LocalSummaryModel model) => _jobs[model.id];

  bool isInstalled(LocalSummaryModel model) => _installed.contains(model.id);

  /// True once the installed set has actually been read from disk.
  bool get hasLoadedInstalled => _loadedInstalled;

  Future<void> refreshInstalled() async {
    if (!engine.supported) {
      _loadedInstalled = true;
      notifyListeners();
      return;
    }
    for (final model in localSummaryModels) {
      if (await engine.isInstalled(model)) {
        _installed.add(model.id);
      } else {
        _installed.remove(model.id);
      }
    }
    _loadedInstalled = true;
    notifyListeners();
  }

  /// Queues a model. Asking twice is a no-op rather than a second download.
  void enqueue(LocalSummaryModel model) {
    if (!engine.supported || _installed.contains(model.id)) return;
    final existing = _jobs[model.id];
    if (existing != null && existing.state != LocalModelDownloadState.failed) {
      return;
    }
    _jobs[model.id] = LocalModelDownloadJob(model);
    _queue.addLast(model.id);
    notifyListeners();
    unawaited(_drain());
  }

  /// Stops a download, whether it has started or is still waiting. The
  /// partial file stays on disk, so asking again resumes where it stopped.
  void cancel(LocalSummaryModel model) {
    final job = _jobs[model.id];
    if (job == null) return;
    job.cancelToken.cancel();
    if (job.state == LocalModelDownloadState.queued ||
        job.state == LocalModelDownloadState.failed) {
      _queue.remove(model.id);
      _jobs.remove(model.id);
    }
    notifyListeners();
  }

  /// Clears a failed job so its model can be tried again cleanly.
  void dismiss(LocalSummaryModel model) {
    final job = _jobs[model.id];
    if (job == null || job.state != LocalModelDownloadState.failed) return;
    _jobs.remove(model.id);
    notifyListeners();
  }

  Future<void> remove(LocalSummaryModel model) async {
    // Never delete the model file out from under a queued/running
    // download: the drain would rename its partial over the deletion
    // and mark the model installed again. Cancel first, then remove.
    // A failed job is dismissed along with its partial.
    final job = _jobs[model.id];
    if (job != null && job.state != LocalModelDownloadState.failed) return;
    if (job != null) _jobs.remove(model.id);
    await engine.delete(model);
    _installed.remove(model.id);
    notifyListeners();
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_queue.isNotEmpty) {
        final id = _queue.removeFirst();
        final job = _jobs[id];
        if (job == null || job.cancelToken.isCancelled) continue;
        job.state = LocalModelDownloadState.running;
        notifyListeners();
        try {
          await engine.download(
            job.model,
            cancelToken: job.cancelToken,
            onProgress: (received, total) {
              job.receivedBytes = received;
              job.totalBytes = total;
              notifyListeners();
            },
          );
          _installed.add(id);
          _jobs.remove(id);
        } on SummaryException catch (error) {
          if (error.failure == SummaryFailure.cancelled) {
            _jobs.remove(id);
          } else {
            job.state = LocalModelDownloadState.failed;
          }
        } catch (error) {
          debugPrint('sepia: downloading ${job.model.id} failed: $error');
          job.state = LocalModelDownloadState.failed;
        }
        notifyListeners();
      }
    } finally {
      _draining = false;
    }
  }
}
