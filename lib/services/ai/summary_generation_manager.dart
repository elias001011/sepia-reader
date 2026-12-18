import 'dart:async';

import 'package:flutter/foundation.dart';

import 'gemini_summary_client.dart';

enum SummaryGenerationState { running, failed, cancelled }

/// One summary being generated for a document.
class SummaryGenerationJob {
  SummaryGenerationState state = SummaryGenerationState.running;
  int progressDone = 0;
  int progressTotal = 1;
  SummaryFailure? failure;

  /// What the job is doing right now, when it has phases (the chat
  /// generating missing summaries before answering, for example).
  /// A short machine-readable tag the window translates; null for the
  /// plain single-phase generation.
  String? phase;

  /// True when generation finished but the document changed meanwhile,
  /// so the result was not saved.
  bool documentChanged = false;
  final SummaryCancelToken cancelToken = SummaryCancelToken();
}

/// Runs summary generation above the summary window, like the voice and
/// model downloads: closing the window leaves generation running, and
/// only the cancel button stops it. Reopening the window shows the same
/// progress instead of offering to generate a second time.
class SummaryGenerationManager extends ChangeNotifier {
  final Map<String, SummaryGenerationJob> _jobs = {};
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

  SummaryGenerationJob? jobFor(String documentId) => _jobs[documentId];

  bool isRunning(String documentId) =>
      _jobs[documentId]?.state == SummaryGenerationState.running;

  /// Starts [run] for [documentId] unless one is already running.
  /// [run] returns false when the result could not be saved because the
  /// document changed during generation.
  void start(
    String documentId,
    Future<bool> Function(
      SummaryCancelToken token,
      void Function(int done, int total) onProgress,
      void Function(String? phase) onPhase,
    )
    run,
  ) {
    if (isRunning(documentId)) return;
    final job = SummaryGenerationJob();
    _jobs[documentId] = job;
    notifyListeners();
    unawaited(_run(documentId, job, run));
  }

  void cancel(String documentId) {
    _jobs[documentId]?.cancelToken.cancel();
  }

  /// Clears a finished/failed job, e.g. after the window showed its error.
  void dismiss(String documentId) {
    final job = _jobs[documentId];
    if (job == null || job.state == SummaryGenerationState.running) return;
    _jobs.remove(documentId);
    notifyListeners();
  }

  /// Cancels and forgets the job at once, running or not: what it was
  /// generating for (the chat, the summary, the document) was deleted,
  /// so neither its progress nor its cancelled/failed state may linger
  /// in a reopened window. The orphaned run still settles in the
  /// background, but its token is cancelled, so its result is
  /// discarded by the caller's checks, and [_run] only ever removes
  /// the job it started — never a newer one for the same document.
  void discard(String documentId) {
    final job = _jobs.remove(documentId);
    if (job == null) return;
    job.cancelToken.cancel();
    notifyListeners();
  }

  Future<void> _run(
    String documentId,
    SummaryGenerationJob job,
    Future<bool> Function(
      SummaryCancelToken token,
      void Function(int done, int total) onProgress,
      void Function(String? phase) onPhase,
    )
    run,
  ) async {
    try {
      final saved = await run(
        job.cancelToken,
        (done, total) {
          job.progressDone = done;
          job.progressTotal = total;
          // A discarded job reporting progress must not repaint a
          // window (or a newer job) it no longer belongs to.
          if (identical(_jobs[documentId], job)) notifyListeners();
        },
        (phase) {
          job.phase = phase;
          if (identical(_jobs[documentId], job)) notifyListeners();
        },
      );
      if (saved) {
        if (identical(_jobs[documentId], job)) _jobs.remove(documentId);
      } else {
        job
          ..state = SummaryGenerationState.failed
          ..documentChanged = true;
      }
    } on SummaryException catch (error) {
      if (error.failure == SummaryFailure.cancelled) {
        // Kept, not removed: the window offers "try again" after a
        // cancel instead of leaving the question hanging with no way
        // to re-ask it. dismiss() clears it on the next start.
        job
          ..state = SummaryGenerationState.cancelled
          ..failure = error.failure;
      } else {
        job
          ..state = SummaryGenerationState.failed
          ..failure = error.failure;
      }
    } catch (error) {
      debugPrint('sepia: summary generation failed: $error');
      job
        ..state = SummaryGenerationState.failed
        ..failure = SummaryFailure.provider;
    }
    notifyListeners();
  }
}
