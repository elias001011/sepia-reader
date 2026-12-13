import '../../models/library_document.dart';
import 'gemini_summary_client.dart';
import 'local_model_catalog.dart';

/// On-device summary generation. The real implementation needs `dart:io`
/// and the llama.cpp runtime, so the web build gets a stub that reports
/// unsupported; the Lite build removes the runtime entirely.
abstract interface class LocalSummaryEngine {
  bool get supported;

  Future<bool> isInstalled(LocalSummaryModel model);

  /// Downloads [model] with `(received, total)` progress. Throws
  /// [SummaryException] on failure or cancellation; a partial file is
  /// never left looking installed.
  Future<void> download(
    LocalSummaryModel model, {
    void Function(int received, int total)? onProgress,
    SummaryCancelToken? cancelToken,
  });

  Future<void> delete(LocalSummaryModel model);

  /// Runs [prompts] sequentially on one loaded model — the chat may
  /// need an extraction pass plus a final answer, and reloading a 1 GB
  /// model between them would dominate the wait.
  Future<List<String>> generateTexts({
    required LocalSummaryModel model,
    required List<String> prompts,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  });

  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  });
}
