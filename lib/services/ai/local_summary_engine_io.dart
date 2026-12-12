import 'dart:async';
import 'dart:io';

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
  @override
  bool get supported => true;

  Future<File> _modelFile(LocalSummaryModel model) async {
    final dir = await getApplicationSupportDirectory();
    final models = Directory('${dir.path}/ai-models');
    return File('${models.path}/${model.id}.gguf');
  }

  @override
  Future<bool> isInstalled(LocalSummaryModel model) async {
    final file = await _modelFile(model);
    if (!await file.exists()) return false;
    // A truncated download must not look installed. The catalog size is
    // approximate, so accept anything within 10% of it.
    final length = await file.length();
    return length > model.approxBytes * 0.9;
  }

  @override
  Future<void> download(
    LocalSummaryModel model, {
    void Function(int received, int total)? onProgress,
    SummaryCancelToken? cancelToken,
  }) async {
    final file = await _modelFile(model);
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    final client = http.Client();
    try {
      final request = http.Request('GET', model.downloadUri);
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw const SummaryException(SummaryFailure.network);
      }
      final total = response.contentLength ?? model.approxBytes;
      var received = 0;
      final sink = part.openWrite();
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
      if (received < model.approxBytes * 0.9) {
        throw const SummaryException(SummaryFailure.network);
      }
      await part.rename(file.path);
    } on SummaryException {
      if (await part.exists()) await part.delete();
      rethrow;
    } catch (_) {
      if (await part.exists()) await part.delete();
      throw const SummaryException(SummaryFailure.network);
    } finally {
      client.close();
    }
  }

  @override
  Future<void> delete(LocalSummaryModel model) async {
    final file = await _modelFile(model);
    if (await file.exists()) await file.delete();
    final part = File('${file.path}.part');
    if (await part.exists()) await part.delete();
  }

  @override
  Future<String> summarize(
    LibraryDocument document, {
    required LocalSummaryModel model,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async {
    if (!await isInstalled(model)) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    cancelToken?.throwIfCancelled();
    final file = await _modelFile(model);
    LlamaEngine engine;
    try {
      engine = await LlamaEngine.load(
        LlamaModel(ModelSource.path(file.path)),
        params: const ModelParams(contextSize: 8192),
      );
    } catch (_) {
      throw const SummaryException(SummaryFailure.provider);
    }
    try {
      return await summarizeInParts(
        document,
        localeTag: localeTag,
        chunkChars: model.chunkChars,
        onProgress: onProgress,
        generate: (prompt) async {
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
          // Poll the cancel token: closing the sheet must stop a long
          // on-device generation, not just discard its result.
          final watcher = Timer.periodic(const Duration(milliseconds: 300), (
            timer,
          ) {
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
        },
      );
    } finally {
      await engine.dispose();
    }
  }
}

LocalSummaryEngine createLocalSummaryEngine() => _IoLocalSummaryEngine();
