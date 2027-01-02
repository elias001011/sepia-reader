import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

enum DownloadJobState { queued, running, failed }

/// Thrown by a [DownloadManager.performDownload] hook to report that
/// the download stopped because it was cancelled, not because it
/// failed: the job is dropped instead of landing in the failed state.
class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// One download in flight or waiting. Subclasses carry the item and
/// whatever progress shape their downloader reports.
abstract class DownloadJob {
  DownloadJobState state = DownloadJobState.queued;

  bool get cancelRequested;
  void requestCancel();

  double get fraction;
}

/// Owns every download of one kind in the app (voice packs, local
/// models): the queue, the installed set and the job states.
///
/// Lives above the screen that starts a download, for two reasons.
/// Closing the sheet used to take the install with it, which for a
/// several-hundred-megabyte model is the difference between "leave it
/// running" and "start over"; and starting several at once used to
/// have them race on the same files. Downloads run one at a time, in
/// the order they were asked for. The rest of the app watches this
/// object rather than owning any of it.
///
/// The two managers used to be near-identical copies; a fix landing
/// in one and not the other was only a matter of time. Subclasses
/// supply the item-specific hooks and keep their public names.
abstract class DownloadManager<T, J extends DownloadJob>
    extends ChangeNotifier {
  final Map<String, J> _jobs = {};
  final Queue<String> _queue = Queue();
  final Set<String> _installed = {};
  bool _draining = false;
  bool _loadedInstalled = false;
  bool _disposed = false;
  final Set<String> _removing = {};

  /// Bumped whenever this manager itself changes what is installed
  /// (a download landing, a removal, a cancelled cleanup), so a
  /// [refreshInstalled] whose disk read started before the change
  /// can tell its snapshot is stale instead of applying it over
  /// the newer state.
  int _installedGeneration = 0;
  int _refreshSequence = 0;

  @override
  void dispose() {
    // Cancel active/queued downloads so the drain loop does not keep
    // launching work after the manager's owner is gone.
    _disposed = true;
    for (final job in _jobs.values) {
      job.requestCancel();
    }
    _queue.clear();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  bool get isSupported;

  String idOf(T item);
  J createJob(T item);

  /// Ids currently installed, read from wherever they live.
  Future<Set<String>> loadInstalledIds();

  /// Downloads [job]'s item, reporting progress on the job and
  /// notifying. Throws [DownloadCancelled] when the job's
  /// cancellation is what stopped it.
  Future<void> performDownload(J job);

  /// Deletes [item]'s files.
  Future<void> performRemove(T item);

  /// Cleanup after a cancelled download (e.g. removing the
  /// half-written files), before the job is dropped.
  Future<void> onDownloadCancelled(J job) async {}

  /// Records a failure on the job beyond its state, if the interface
  /// shows more than "failed".
  void onDownloadFailed(J job, Object error) {}

  /// Jobs in flight or waiting, oldest first.
  List<J> get jobs => [
    for (final id in [
      ..._jobs.keys.where((id) => _jobs[id]!.state == DownloadJobState.running),
      ..._queue,
      ..._jobs.keys.where((id) => _jobs[id]!.state == DownloadJobState.failed),
    ])
      ?_jobs[id],
  ];

  J? jobFor(T item) => _jobs[idOf(item)];

  bool isInstalled(T item) => _installed.contains(idOf(item));

  /// True once the installed set has actually been read from disk, so
  /// the interface can tell "nothing installed" from "not looked yet".
  bool get hasLoadedInstalled => _loadedInstalled;

  Future<void> refreshInstalled() async {
    if (!isSupported) {
      _loadedInstalled = true;
      // Yield before notifying, so listeners are not rebuilt during
      // the frame that called this (sheets call it from initState;
      // in Lite, where nothing is ever supported, this was a real
      // rebuild-during-build). The supported path already gets the
      // yield from its await on loadInstalledIds().
      await Future<void>.delayed(Duration.zero);
      notifyListeners();
      return;
    }
    final sequence = ++_refreshSequence;
    while (true) {
      final generation = _installedGeneration;
      final installed = await loadInstalledIds();
      // A newer refresh owns the answer now; applying this older
      // snapshot after it would rewind the installed set.
      if (sequence != _refreshSequence) return;
      // A download landed (or a removal finished) while the disk
      // was being read: the snapshot predates it, so read again
      // instead of un-installing what just finished.
      if (generation != _installedGeneration) continue;
      _installed
        ..clear()
        ..addAll(installed);
      _loadedInstalled = true;
      notifyListeners();
      return;
    }
  }

  /// Queues an item. Asking twice is a no-op rather than a second
  /// download.
  void enqueue(T item) {
    final id = idOf(item);
    if (_disposed ||
        !isSupported ||
        _installed.contains(id) ||
        _removing.contains(id)) {
      return;
    }
    final existing = _jobs[id];
    if (existing != null && existing.state != DownloadJobState.failed) return;
    _jobs[id] = createJob(item);
    _queue.addLast(id);
    notifyListeners();
    unawaited(_drain());
  }

  /// Stops a download, whether it has started or is still waiting.
  /// On a failed job there is nothing to stop: cancelling dismisses
  /// it, so the sheet's close button never leaves a dead job behind.
  void cancel(T item) {
    final job = _jobs[idOf(item)];
    if (job == null) return;
    job.requestCancel();
    if (job.state == DownloadJobState.queued ||
        job.state == DownloadJobState.failed) {
      _queue.remove(idOf(item));
      _jobs.remove(idOf(item));
    }
    notifyListeners();
  }

  /// Clears a failed job so its item can be tried again.
  void dismiss(T item) {
    final job = _jobs[idOf(item)];
    if (job == null || job.state != DownloadJobState.failed) return;
    _jobs.remove(idOf(item));
    notifyListeners();
  }

  Future<void> remove(T item) async {
    final id = idOf(item);
    // Never delete files out from under a queued/running install or double-remove.
    final job = _jobs[id];
    if ((job != null && job.state != DownloadJobState.failed) ||
        !_removing.add(id)) {
      return;
    }
    if (job != null) _jobs.remove(id);
    try {
      await performRemove(item);
      _installed.remove(id);
      _installedGeneration++;
      notifyListeners();
    } finally {
      _removing.remove(id);
    }
  }

  Future<void> _drain() async {
    if (_draining || _disposed) return;
    _draining = true;
    try {
      while (!_disposed && _queue.isNotEmpty) {
        final id = _queue.removeFirst();
        final job = _jobs[id];
        if (job == null || job.cancelRequested) continue;
        job.state = DownloadJobState.running;
        notifyListeners();
        try {
          await performDownload(job);
          if (job.cancelRequested || _disposed) {
            throw const DownloadCancelled();
          }
          _installed.add(id);
          _installedGeneration++;
          _jobs.remove(id);
        } on DownloadCancelled {
          try {
            await onDownloadCancelled(job);
          } catch (error) {
            // Cleanup failing (e.g. removing half-written voice
            // files) must not wedge the queue: the job still goes
            // away and the downloads behind it still run.
            debugPrint('sepia: cleaning up cancelled $id failed: $error');
          }
          // The cleanup took files back; a refresh snapshot from
          // before it must not resurrect the pack as installed.
          _installedGeneration++;
          _jobs.remove(id);
        } catch (error) {
          debugPrint('sepia: downloading $id failed: $error');
          job.state = DownloadJobState.failed;
          onDownloadFailed(job, error);
        }
        notifyListeners();
      }
    } finally {
      _draining = false;
    }
  }
}
