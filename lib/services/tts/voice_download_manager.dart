import '../download_manager.dart';
import 'voice_catalog.dart';
import 'voice_store.dart';

typedef VoiceDownloadState = DownloadJobState;

/// One pack being fetched.
class VoiceDownloadJob extends DownloadJob {
  VoiceDownloadJob(this.pack);

  final VoicePack pack;
  VoiceInstallProgress? progress;
  String? error;

  @override
  bool cancelRequested = false;

  @override
  void requestCancel() => cancelRequested = true;

  @override
  double get fraction => progress?.fraction ?? 0;
}

/// Owns every voice download in the app. The queueing lives in
/// [DownloadManager]; this supplies the voice store behind it.
class VoiceDownloadManager
    extends DownloadManager<VoicePack, VoiceDownloadJob> {
  VoiceDownloadManager({VoiceStorage? store}) : store = store ?? VoiceStore();

  /// Typed to the narrow interface, not the concrete store: this class
  /// does not need repository listings or filesystem paths, and not
  /// knowing about them is what makes its queueing testable on its own.
  final VoiceStorage store;

  @override
  bool get isSupported => store.isSupported;

  @override
  String idOf(VoicePack pack) => pack.id;

  @override
  VoiceDownloadJob createJob(VoicePack pack) => VoiceDownloadJob(pack);

  @override
  Future<Set<String>> loadInstalledIds() async =>
      (await store.installedPacks()).map((pack) => pack.id).toSet();

  @override
  Future<void> performDownload(VoiceDownloadJob job) async {
    try {
      await store.install(
        job.pack,
        onProgress: (progress) {
          job.progress = progress;
          notifyListeners();
        },
        shouldCancel: () => job.cancelRequested,
      );
    } on VoiceInstallCancelled {
      throw const DownloadCancelled();
    }
  }

  @override
  Future<void> onDownloadCancelled(VoiceDownloadJob job) async {
    // A half-finished install is not a voice; take the files back.
    await store.remove(job.pack);
  }

  @override
  void onDownloadFailed(VoiceDownloadJob job, Object error) {
    job.error = '$error';
  }

  @override
  Future<void> performRemove(VoicePack pack) => store.remove(pack);
}
