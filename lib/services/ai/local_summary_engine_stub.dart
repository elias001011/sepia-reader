import '../../models/library_document.dart';
import 'gemini_summary_client.dart';
import 'local_model_catalog.dart';
import 'local_summary_types.dart';

/// Stand-in for the web build and for Lite (which ships no on-device
/// runtime on any platform): reports unsupported, so only Gemini is
/// offered there.
class _UnsupportedLocalSummaryEngine implements LocalSummaryEngine {
  const _UnsupportedLocalSummaryEngine();

  @override
  bool get supported => false;

  @override
  Future<bool> isInstalled(LocalSummaryModel model) async => false;

  @override
  Future<void> download(
    LocalSummaryModel model, {
    void Function(int received, int total)? onProgress,
    SummaryCancelToken? cancelToken,
  }) async => throw const SummaryException(SummaryFailure.notConfigured);

  @override
  Future<void> delete(LocalSummaryModel model) async {}

  @override
  Future<List<String>> generateTexts({
    required LocalSummaryModel model,
    required List<String> prompts,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => throw const SummaryException(SummaryFailure.notConfigured);

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async => throw const SummaryException(SummaryFailure.notConfigured);
}

LocalSummaryEngine createLocalSummaryEngine() =>
    const _UnsupportedLocalSummaryEngine();
