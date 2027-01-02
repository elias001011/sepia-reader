import '../download_manager.dart';
import 'gemini_summary_client.dart';
import 'local_model_catalog.dart';
import 'local_summary_engine.dart';

typedef LocalModelDownloadState = DownloadJobState;

/// One local summary model being fetched.
class LocalModelDownloadJob extends DownloadJob {
  LocalModelDownloadJob(this.model);

  final LocalSummaryModel model;
  int receivedBytes = 0;
  int totalBytes = 0;
  SummaryCancelToken cancelToken = SummaryCancelToken();

  @override
  bool get cancelRequested => cancelToken.isCancelled;

  @override
  void requestCancel() => cancelToken.cancel();

  @override
  double get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0, 1) : 0;
}

/// Owns every local-model download in the app. The queueing lives in
/// [DownloadManager]; this supplies the on-device engine behind it,
/// so closing the settings sheet leaves a 1.1 GB download running
/// with its progress and cancel intact.
class LocalModelDownloadManager
    extends DownloadManager<LocalSummaryModel, LocalModelDownloadJob> {
  LocalModelDownloadManager({LocalSummaryEngine? engine})
    : engine = engine ?? createLocalSummaryEngine();

  final LocalSummaryEngine engine;

  @override
  bool get isSupported => engine.supported;

  @override
  String idOf(LocalSummaryModel model) => model.id;

  @override
  LocalModelDownloadJob createJob(LocalSummaryModel model) =>
      LocalModelDownloadJob(model);

  @override
  Future<Set<String>> loadInstalledIds() async {
    final installed = <String>{};
    for (final model in localSummaryModels) {
      if (await engine.isInstalled(model)) installed.add(model.id);
    }
    return installed;
  }

  @override
  Future<void> performDownload(LocalModelDownloadJob job) async {
    var lastPercent = -1;
    var lastNotifiedAt = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      await engine.download(
        job.model,
        cancelToken: job.cancelToken,
        onProgress: (received, total) {
          job.receivedBytes = received;
          job.totalBytes = total;
          final percent = total > 0 ? ((received / total) * 100).round() : -1;
          final now = DateTime.now();
          final done = total > 0 && received >= total;
          if (done ||
              percent != lastPercent ||
              now.difference(lastNotifiedAt).inMilliseconds >= 150) {
            lastPercent = percent;
            lastNotifiedAt = now;
            notifyListeners();
          }
        },
      );
    } on SummaryException catch (error) {
      // The partial file stays on disk, so asking again resumes
      // where it stopped; only the job goes away.
      if (error.failure == SummaryFailure.cancelled) {
        throw const DownloadCancelled();
      }
      rethrow;
    }
  }

  @override
  Future<void> performRemove(LocalSummaryModel model) => engine.delete(model);
}
