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

/// llama.cpp-backed local summaries. The model file lives in the app
/// support directory, downloaded on demand; the engine is loaded per
/// summary and disposed right after, so a 1 GB model never stays resident
/// while the user is just reading.
class _IoLocalSummaryEngine implements LocalSummaryEngine {
  _IoLocalSummaryEngine({
    http.Client Function()? clientFactory,
    this._supportDirectoryPath,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  /// Injectable for tests: a fake HTTP client and a temp directory
  /// exercise resume/integrity without a 1.1 GB download.
  final http.Client Function() _clientFactory;
  final Future<String> Function()? _supportDirectoryPath;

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
    return await file.exists() && await file.length() > model.approxBytes * 0.9;
  }

  @override
  Future<void> download(
    LocalSummaryModel model, {
    SummaryCancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    final file = await _modelFile(model);
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    // Resume a partial download instead of starting a 1.1 GB file over:
    // ask the server for the bytes after what is already on disk.
    var existing = await part.exists() ? await part.length() : 0;
    if (existing > model.approxBytes * 1.1) {
      // Bigger than the model can plausibly be: not a prefix of it.
      await part.delete();
      existing = 0;
    }
    final client = _clientFactory();
    try {
      Future<http.StreamedResponse> requestFrom(int offset) {
        final request = http.Request('GET', model.downloadUri);
        if (offset > 0) request.headers['Range'] = 'bytes=$offset-';
        return client.send(request);
      }

      var response = await requestFrom(existing);
      if (response.statusCode == 416 && existing > 0) {
        // Range beyond the end: the partial file already holds the
        // whole model (the app died between finishing and renaming),
        // or it is not a prefix at all. The Content-Range header
        // carries the real total when the server sends it.
        final total = _contentRangeTotal(response.headers['content-range']);
        await response.stream.drain<void>();
        if (total != null && existing == total) {
          await part.rename(file.path);
          onProgress?.call(existing, existing);
          return;
        }
        if (total == null && existing >= model.approxBytes * 0.9) {
          // No total to check against, but the size is plausible for
          // a complete file: install it instead of looping on 416.
          await part.rename(file.path);
          onProgress?.call(existing, existing);
          return;
        }
        await part.delete();
        existing = 0;
        response = await requestFrom(0);
      }
      final resumed = existing > 0 && response.statusCode == 206;
      if (response.statusCode != 200 && !resumed) {
        await response.stream.drain<void>();
        throw const SummaryException(SummaryFailure.network);
      }
      // The real total when the server states it: Content-Range on a
      // resumed response, Content-Length otherwise. Integrity is
      // checked against this, not only against the catalog estimate,
      // so a truncated stream never installs as a complete model.
      final statedTotal = resumed
          ? _contentRangeTotal(response.headers['content-range']) ??
                (response.contentLength == null
                    ? null
                    : existing + response.contentLength!)
          : response.contentLength;
      final total = statedTotal ?? model.approxBytes;
      var received = resumed ? existing : 0;
      final sink = part.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in response.stream) {
          cancelToken?.throwIfCancelled();
          received += chunk.length;
          sink.add(chunk);
          onProgress?.call(received, total);
        }
      } finally {
        await sink.close();
      }
      if (statedTotal != null && received != statedTotal) {
        // Short (or overlong) against the server's own total: keep
        // the partial file for resume, install nothing.
        throw const SummaryException(SummaryFailure.network);
      }
      if (received < model.approxBytes * 0.9) {
        throw const SummaryException(SummaryFailure.network);
      }
      await part.rename(file.path);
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

  /// Total size from a `Content-Range: bytes start-end/total` header,
  /// or null when absent/`*`.
  static int? _contentRangeTotal(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash == -1) return null;
    return int.tryParse(header.substring(slash + 1).trim());
  }

  @override
  Future<void> delete(LocalSummaryModel model) async {
    final file = await _modelFile(model);
    if (await file.exists()) await file.delete();
    final part = File('${file.path}.part');
    if (await part.exists()) await part.delete();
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
  }) async {
    cancelToken?.throwIfCancelled();
    final engine = await _load(model);
    try {
      final answers = <String>[];
      for (var i = 0; i < prompts.length; i++) {
        onProgress?.call(i, prompts.length);
        answers.add(await _generateOne(engine, prompts[i], cancelToken));
        onProgress?.call(i + 1, prompts.length);
      }
      return answers;
    } finally {
      await engine.dispose();
    }
  }

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    final engine = await _load(model);
    try {
      return await summarizeInParts(
        document,
        localeTag: localeTag,
        chunkChars: model.chunkChars,
        onProgress: onProgress,
        generate: (prompt) => _generateOne(engine, prompt, cancelToken),
      );
    } finally {
      await engine.dispose();
    }
  }
}

LocalSummaryEngine createLocalSummaryEngine() => _IoLocalSummaryEngine();

/// Test seam for the download path (resume, 416, integrity) with a
/// fake HTTP client and a temporary support directory.
@visibleForTesting
LocalSummaryEngine createLocalSummaryEngineForTest({
  required http.Client Function() clientFactory,
  required Future<String> Function() supportDirectoryPath,
}) => _IoLocalSummaryEngine(
  clientFactory: clientFactory,
  supportDirectoryPath: supportDirectoryPath,
);
