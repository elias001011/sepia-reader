import 'dart:async';

import 'package:flutter/foundation.dart';

import 'gemini_summary_client.dart';
import 'summary_batch.dart';

enum SummaryGenerationState {
  queued,
  running,
  done,
  failed,
  cancelled,
  skipped,
}

/// One generation pass: returns false when the result could not be
/// saved because the document changed during generation.
typedef SummaryRun = Future<bool> Function(
  SummaryCancelToken token,
  void Function(int done, int total) onProgress,
  void Function(String? phase) onPhase,
);

/// One summary being generated for a document — or, in a batch, one
/// line of the batch: queued, running, done, failed, cancelled or
/// skipped. The batch list and the per-document job map hold the same
/// object, so the card, the detail sheet and the summary window can
/// never disagree about what a document is doing.
class SummaryGenerationJob {
  SummaryGenerationJob({
    required this.documentId,
    this.title = '',
    this.parallelLimit = SummaryGenerationManager.unlimited,
    this.inBatch = false,
    this.batchOwned = true,
    SummarySkipReason? skipReason,
  }) : skipReason = skipReason,
       state = skipReason == null
           ? SummaryGenerationState.queued
           : SummaryGenerationState.skipped;

  final String documentId;

  /// The document's title when the job was queued, for the batch card
  /// and detail list. The document itself may be renamed or deleted
  /// while the batch runs; the line still says what it was for.
  final String title;

  /// How many jobs of this kind may run at once: 1 for the on-device
  /// model (memory), 2 for Gemini, unlimited for the chat instance,
  /// whose jobs are sequential inside themselves already.
  final int parallelLimit;

  /// Batch lines are kept when they finish — the detail list is the
  /// record of what the batch did. A plain individual job still
  /// disappears on success, as it always has.
  final bool inBatch;

  /// False for an individual regeneration that replaced a settled
  /// batch line for display: cancelling/stopping the batch must not
  /// take it down, and it alone must not make a finished batch
  /// "active" again.
  final bool batchOwned;

  SummaryGenerationState state;
  int progressDone = 0;
  int progressTotal = 1;
  SummaryFailure? failure;
  SummarySkipReason? skipReason;

  /// What the job is doing right now, when it has phases (the chat
  /// generating missing summaries before answering, for example).
  /// A short machine-readable tag the window translates; null for the
  /// plain single-phase generation.
  String? phase;

  /// True when generation finished but the document changed meanwhile,
  /// so the result was not saved.
  bool documentChanged = false;

  /// True when the job actually waited in the queue instead of
  /// starting at once. The controller revalidates the AI config
  /// before a waited job runs: consent revoked while it sat in the
  /// queue must stop it, even though it was fine when requested.
  bool waitedInQueue = false;

  final SummaryCancelToken cancelToken = SummaryCancelToken();
  SummaryRun? _run;

  bool get isActive =>
      state == SummaryGenerationState.queued ||
      state == SummaryGenerationState.running;
}

/// One entry handed to [SummaryGenerationManager.startBatch]: a
/// document to generate ([run] set) or one the plan skipped
/// ([skipReason] set, no call ever made for it).
class SummaryBatchEntry {
  const SummaryBatchEntry.generate({
    required this.documentId,
    required this.title,
    required SummaryRun this.run,
  }) : skipReason = null;

  const SummaryBatchEntry.skipped({
    required this.documentId,
    required this.title,
    required SummarySkipReason this.skipReason,
  }) : run = null;

  final String documentId;
  final String title;
  final SummaryRun? run;
  final SummarySkipReason? skipReason;
}

/// A batch of summaries: the lines the confirmation sheet promised,
/// in order, kept until dismissed so the floating card and the detail
/// sheet can show what happened after the sheet closed.
class SummaryBatch {
  SummaryBatch(this.items);
  final List<SummaryGenerationJob> items;

  /// Set when a fatal failure (quota, authentication, configuration
  /// gone, local queue wedged) stopped the batch: the pending lines
  /// were failed with it instead of each repeating the same failure.
  SummaryFailure? fatalFailure;

  bool get isActive => items.any((item) => item.batchOwned && item.isActive);

  /// Lines that were meant to generate (skipped ones never count
  /// towards the total the card reports).
  int get total =>
      items.where((i) => i.state != SummaryGenerationState.skipped).length;

  int get doneCount =>
      items.where((i) => i.state == SummaryGenerationState.done).length;

  int get failedCount =>
      items.where((i) => i.state == SummaryGenerationState.failed).length;

  int get settledCount => items
      .where(
        (i) =>
            i.state == SummaryGenerationState.done ||
            i.state == SummaryGenerationState.failed ||
            i.state == SummaryGenerationState.cancelled,
      )
      .length;
}

/// Failures that would hit every remaining document of a batch the
/// same way. Continuing past one only burns the rest of the batch on
/// a known-dead provider, so the batch stops and the pending lines
/// are marked failed with it, ready for one retry.
bool isFatalSummaryFailure(SummaryFailure failure) => switch (failure) {
  SummaryFailure.quota ||
  SummaryFailure.authentication ||
  SummaryFailure.notConfigured ||
  SummaryFailure.localStuck => true,
  _ => false,
};

/// Runs summary generation above the summary window, like the voice and
/// model downloads: closing the window leaves generation running, and
/// only the cancel button stops it. Reopening the window shows the same
/// progress instead of offering to generate a second time.
///
/// One FIFO queue for everything this instance runs. A batch (3.0)
/// enqueues its documents with the provider's parallelism — Gemini 2,
/// on-device 1 — and an individual summary requested during a batch
/// joins the same queue behind it instead of jumping ahead or running
/// a second local model alongside. The chat uses a separate instance
/// with no limit and no batch, exactly as before: its attach job is
/// already sequential inside itself, and two managers were never one
/// truth about "is it generating" — the batch lives here, where the
/// summaries it generates live.
class SummaryGenerationManager extends ChangeNotifier {
  static const unlimited = 1 << 30;

  final Map<String, SummaryGenerationJob> _jobs = {};
  final List<SummaryGenerationJob> _queue = [];
  SummaryBatch? _batch;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    for (final job in _jobs.values) {
      job.cancelToken.cancel();
      job._run = null;
    }
    for (final job in _queue) {
      job._run = null;
    }
    _queue.clear();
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

  /// Queued or running: a second generation for the document must not
  /// start, and a batch classifies it as already generating.
  bool isActive(String documentId) => _jobs[documentId]?.isActive ?? false;

  SummaryBatch? get batch => _batch;

  bool get hasActiveBatch => _batch?.isActive ?? false;

  int get _runningCount => _jobs.values
      .where((j) => j.state == SummaryGenerationState.running)
      .length;

  /// Starts [run] for [documentId] unless one is already queued or
  /// running. With a [parallelLimit] below the jobs already running
  /// it waits in the queue — behind a batch, when one is going.
  void start(
    String documentId,
    SummaryRun run, {
    int parallelLimit = unlimited,
    String title = '',
  }) {
    if (isActive(documentId)) return;
    // Regenerating a document that has a settled line in the batch
    // (failed, cancelled, done, skipped) replaces that line with
    // this run: the card and detail then show the regeneration as
    // it happens instead of still claiming the old failure after
    // the individual summary already succeeded. The line only
    // settles done when this run actually saves — a regeneration
    // that fails again leaves the line failed, not resolved.
    final batch = _batch;
    final batchIndex =
        batch?.items.indexWhere((item) => item.documentId == documentId) ?? -1;
    final job = SummaryGenerationJob(
      documentId: documentId,
      title: title.isNotEmpty
          ? title
          : batchIndex >= 0
          ? batch!.items[batchIndex].title
          : title,
      parallelLimit: parallelLimit,
      inBatch: batchIndex >= 0,
      batchOwned: batchIndex < 0,
    ).._run = run;
    if (batchIndex >= 0) batch!.items[batchIndex] = job;
    _jobs[documentId] = job;
    _enqueue(job);
    notifyListeners();
  }

  /// Starts a batch: one at a time, ever. Returns false when a batch
  /// is already active (the sheet then offers its detail instead of
  /// a second batch). A finished batch is replaced. Documents that
  /// turn out to be generating already — the plan should have caught
  /// them, a race could still slip one in — become skipped lines
  /// rather than second jobs.
  bool startBatch(
    List<SummaryBatchEntry> entries, {
    required int parallelLimit,
  }) {
    if (hasActiveBatch) return false;
    final items = <SummaryGenerationJob>[];
    for (final entry in entries) {
      final run = entry.run;
      if (run == null || isActive(entry.documentId)) {
        items.add(
          SummaryGenerationJob(
            documentId: entry.documentId,
            title: entry.title,
            inBatch: true,
            skipReason: run == null
                ? entry.skipReason
                : SummarySkipReason.alreadyGenerating,
          ),
        );
        continue;
      }
      final job = SummaryGenerationJob(
        documentId: entry.documentId,
        title: entry.title,
        parallelLimit: parallelLimit,
        inBatch: true,
      ).._run = run;
      _jobs[entry.documentId] = job;
      items.add(job);
    }
    // The old finished batch's lines leave the job map with it, so a
    // stale done/failed line never greets a reopened summary window.
    _forgetBatchJobs();
    _batch = SummaryBatch(items);
    for (final item in items) {
      if (item.state == SummaryGenerationState.queued) _enqueue(item);
    }
    notifyListeners();
    return true;
  }

  /// Requeues the batch's failed lines with fresh [runs] (the
  /// controller rebuilds them from the documents as they are now, so
  /// a document edited since the batch retries its current version).
  /// A failed line with a [skips] entry became unnecessary meanwhile
  /// — fresh summary, emptied, already generating — and one with
  /// neither is gone (deleted) and settles as cancelled. Done and
  /// cancelled lines are never retried: cancelling was a decision.
  bool retryBatch({
    required Map<String, SummaryRun> runs,
    Map<String, SummarySkipReason> skips = const {},
    required int parallelLimit,
  }) {
    final batch = _batch;
    if (batch == null || batch.isActive) return false;
    var requeued = false;
    for (var index = 0; index < batch.items.length; index++) {
      final item = batch.items[index];
      if (item.state != SummaryGenerationState.failed) continue;
      final run = runs[item.documentId];
      final skip = skips[item.documentId];
      item
        ..failure = null
        ..documentChanged = false
        ..progressDone = 0
        ..progressTotal = 1
        ..waitedInQueue = false;
      if (run != null && !isActive(item.documentId)) {
        // A fresh job object: the old one's cancel token may already
        // be cancelled, and the batch line must be the map's job.
        final job = SummaryGenerationJob(
          documentId: item.documentId,
          title: item.title,
          parallelLimit: parallelLimit,
          inBatch: true,
        ).._run = run;
        batch.items[index] = job;
        _jobs[item.documentId] = job;
        _enqueue(job);
        requeued = true;
      } else if (skip != null || isActive(item.documentId)) {
        item
          ..state = SummaryGenerationState.skipped
          ..skipReason = skip ?? SummarySkipReason.alreadyGenerating;
        if (identical(_jobs[item.documentId], item)) {
          _jobs.remove(item.documentId);
        }
      } else {
        item.state = SummaryGenerationState.cancelled;
      }
    }
    if (requeued) batch.fatalFailure = null;
    notifyListeners();
    return requeued;
  }

  void _enqueue(SummaryGenerationJob job) {
    _queue.add(job);
    _pump();
    if (job.state == SummaryGenerationState.queued) job.waitedInQueue = true;
  }

  /// Starts queued jobs in order while the head of the queue allows
  /// another parallel job. Strict FIFO: a job never jumps ahead of
  /// one queued before it, which is what puts an individual summary
  /// behind the batch it was requested during.
  void _pump() {
    if (_disposed) return;
    while (!_disposed && _queue.isNotEmpty) {
      final head = _queue.first;
      if (_runningCount >= head.parallelLimit) return;
      _queue.removeAt(0);
      head.state = SummaryGenerationState.running;
      unawaited(_run(head));
    }
  }

  /// Cancels one document's job: a queued one settles as cancelled
  /// at once (its run never starts, no call is spent), a running one
  /// gets its token cancelled.
  void cancel(String documentId) {
    final job = _jobs[documentId];
    if (job == null) return;
    if (job.state == SummaryGenerationState.queued) {
      _queue.remove(job);
      job
        .._run = null
        ..state = SummaryGenerationState.cancelled
        ..failure = SummaryFailure.cancelled;
      notifyListeners();
      _pump();
    } else if (job.state == SummaryGenerationState.running) {
      job.cancelToken.cancel();
    }
  }

  /// Cancels the whole batch: queued lines settle cancelled, running
  /// ones get their tokens cancelled. Lines already done stay done —
  /// each summary persisted as it finished.
  void cancelBatch() {
    final batch = _batch;
    if (batch == null) return;
    for (final item in batch.items) {
      if (!item.batchOwned) continue;
      if (item.state == SummaryGenerationState.queued) {
        _queue.remove(item);
        item
          .._run = null
          ..state = SummaryGenerationState.cancelled
          ..failure = SummaryFailure.cancelled;
      } else if (item.state == SummaryGenerationState.running) {
        item.cancelToken.cancel();
      }
    }
    notifyListeners();
    _pump();
  }

  /// Clears a finished batch and its lines. An active batch cannot be
  /// dismissed away — cancel it first; the card is the way back to it.
  void dismissBatch() {
    if (_batch == null || hasActiveBatch) return;
    _forgetBatchJobs();
    _batch = null;
    notifyListeners();
  }

  void _forgetBatchJobs() {
    final batch = _batch;
    if (batch == null) return;
    for (final item in batch.items) {
      if (identical(_jobs[item.documentId], item) && !item.isActive) {
        _jobs.remove(item.documentId);
      }
    }
  }

  /// Clears a finished/failed job, e.g. after the window showed its error.
  void dismiss(String documentId) {
    final job = _jobs[documentId];
    if (job == null || job.isActive) return;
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
  /// A batch line for the document settles as cancelled in the list,
  /// so the detail still accounts for every promised document.
  void discard(String documentId) {
    final job = _jobs.remove(documentId);
    // The batch line reflects the deletion even when it had already
    // settled (or its job was dismissed from the map): a failed
    // line whose summary/document was just deleted must not keep
    // offering a retry that would regenerate what the user removed,
    // and a done line must not keep claiming a summary that is gone.
    final batchItem = _batch?.items
        .where((item) => item.documentId == documentId)
        .firstOrNull;
    if (job == null && batchItem == null) return;
    if (job != null) {
      _queue.remove(job);
      job._run = null;
      job.cancelToken.cancel();
    }
    for (final line in {job, batchItem}.whereType<SummaryGenerationJob>()) {
      line
        ..state = SummaryGenerationState.cancelled
        ..failure = SummaryFailure.cancelled
        ..documentChanged = false;
    }
    notifyListeners();
    _pump();
  }

  Future<void> _run(SummaryGenerationJob job) async {
    final documentId = job.documentId;
    final run = job._run;
    // Drop the closure reference immediately so captured LibraryDocument
    // bodies are eligible for GC once this run finishes.
    job._run = null;
    if (run == null) return;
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
      // Discarded while running (document or summary deleted): the
      // line already settled as cancelled in discard(), and the
      // orphaned result must not rewrite it — the caller's save
      // checks are what kept it from landing.
      if (!identical(_jobs[documentId], job)) {
        notifyListeners();
        _pump();
        return;
      }
      if (saved) {
        job.state = SummaryGenerationState.done;
        final stillInCurrentBatch =
            _batch?.items.any((item) => identical(item, job)) ?? false;
        if (!stillInCurrentBatch) _jobs.remove(documentId);
      } else {
        job
          ..state = SummaryGenerationState.failed
          ..documentChanged = true;
      }
    } on SummaryException catch (error) {
      if (!identical(_jobs[documentId], job)) {
        // Orphaned as above; a fatal failure still stops the batch's
        // pending lines, which would only repeat it.
        if (job.inBatch &&
            job.batchOwned &&
            isFatalSummaryFailure(error.failure)) {
          _stopBatchPending(error.failure);
        }
        notifyListeners();
        _pump();
        return;
      }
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
        if (job.inBatch &&
            job.batchOwned &&
            isFatalSummaryFailure(error.failure)) {
          _stopBatchPending(error.failure);
        }
      }
    } catch (error) {
      debugPrint('sepia: summary generation failed: $error');
      if (identical(_jobs[documentId], job)) {
        job
          ..state = SummaryGenerationState.failed
          ..failure = SummaryFailure.provider;
      }
    }
    notifyListeners();
    _pump();
  }

  /// A fatal failure stops the batch's pending lines: they settle as
  /// failed with the same failure — not cancelled, because retrying
  /// the failures is exactly how the batch resumes once the cause is
  /// fixed. Lines already running finish on their own; the call was
  /// already spent. An individual job queued behind the batch is not
  /// the batch's to stop.
  void _stopBatchPending(SummaryFailure failure) {
    final batch = _batch;
    if (batch == null) return;
    var stopped = false;
    for (final item in batch.items) {
      if (!item.batchOwned) continue;
      if (item.state != SummaryGenerationState.queued) continue;
      _queue.remove(item);
      item
        ..state = SummaryGenerationState.failed
        ..failure = failure;
      stopped = true;
    }
    // Only a batch that actually had pending lines stopped. An
    // individual regeneration of a settled line failing fatally
    // after the batch finished must not rewrite the finished batch
    // as "stopped" in its detail.
    if (stopped) batch.fatalFailure = failure;
  }
}
