import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/library_document.dart';
import 'ai_config.dart';

/// Why a summary generation failed, in terms the window can explain without
/// echoing the document or the API key back at the user.
enum SummaryFailure {
  notConfigured,
  emptyDocument,
  cancelled,
  authentication,
  quota,
  network,
  provider,
  emptyResult,

  /// The on-device generation queue wedged (native call never came
  /// back) and is poisoned until the app restarts; see the watchdog
  /// in LocalModelGenerationQueue.
  localStuck,
}

class SummaryException implements Exception {
  const SummaryException(this.failure);
  final SummaryFailure failure;
  @override
  String toString() => 'SummaryException($failure)';
}

/// Cooperative cancellation between requests. [whenCancelled] also lets
/// an in-flight request be aborted on the wire (see the Gemini client),
/// so cancelling frees the job at once instead of whenever the provider
/// eventually answers.
class SummaryCancelToken {
  bool _cancelled = false;
  final Completer<void> _cancelledCompleter = Completer<void>();
  bool get isCancelled => _cancelled;

  /// Completes when [cancel] is called; never completes with an error,
  /// as `AbortableRequest.abortTrigger` requires.
  Future<void> get whenCancelled => _cancelledCompleter.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cancelledCompleter.complete();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const SummaryException(SummaryFailure.cancelled);
  }
}

/// Splits [content] into chunks of at most [maxChars], preferring paragraph
/// and line boundaries so a chunk rarely starts mid-sentence.
List<String> splitSummaryChunks(String content, {int maxChars = 100000}) {
  final text = content.trim();
  if (text.length <= maxChars) return [text];
  final chunks = <String>[];
  var start = 0;
  while (start < text.length) {
    var end = start + maxChars;
    if (end >= text.length) {
      chunks.add(text.substring(start).trim());
      break;
    }
    // Back up to the last paragraph break, then line break, then space —
    // but never so far that the chunk becomes mostly empty.
    final floor = start + maxChars ~/ 2;
    var cut = text.lastIndexOf('\n\n', end);
    if (cut < floor) cut = text.lastIndexOf('\n', end);
    if (cut < floor) cut = text.lastIndexOf(' ', end);
    if (cut < floor) cut = end;
    chunks.add(text.substring(start, cut).trim());
    start = cut;
    while (start < text.length && ' \n\r\t'.contains(text[start])) {
      start++;
    }
  }
  return chunks.where((chunk) => chunk.isNotEmpty).toList(growable: false);
}

/// The fixed instruction sent with every summary request. The summary
/// language is the operating system's locale, whatever language the
/// document itself is in.
String summaryPrompt({
  required String title,
  required String localeTag,
  required String body,
  bool partial = false,
  bool combining = false,
}) {
  final task = combining
      ? 'Combine the partial summaries below into one faithful summary of '
            'the whole document.'
      : partial
      ? 'Summarize this part of a longer document, keeping the facts, '
            'names and order needed to combine it with the other parts.'
      : 'Summarize the document below.';
  return '''
$task Write the summary in the language identified by the BCP 47 tag "$localeTag", even if the document is in another language. Be faithful: do not invent facts, keep names, dates and numbers exact, and skip meta commentary about the summary itself. Use simple Markdown: a short opening paragraph, then bullet points only if they genuinely help.

Document title: ${title.length > 200 ? title.substring(0, 200) : title}

---
$body''';
}

/// Summarizes [document] through [generate] (one prompt in, one summary
/// out), splitting long documents into parts and combining them. The
/// combine step itself recurses in groups that fit [chunkChars], so a
/// very long document never produces one oversized final prompt.
/// [onProgress] reports `(done, total)` generation passes; the total can
/// grow when combining needs more than one round.
Future<String> summarizeInParts(
  LibraryDocument document, {
  required String localeTag,
  required int chunkChars,
  required Future<String> Function(String prompt) generate,
  void Function(int done, int total)? onProgress,
}) async {
  if (document.content.trim().isEmpty) {
    throw const SummaryException(SummaryFailure.emptyDocument);
  }
  final chunks = splitSummaryChunks(document.content, maxChars: chunkChars);
  var done = 0;
  var total = chunks.length == 1 ? 1 : chunks.length + 1;
  void report() => onProgress?.call(done, total);

  Future<String> run(
    String body, {
    bool partial = false,
    bool combining = false,
  }) async {
    report();
    final text = await generate(
      summaryPrompt(
        title: document.title,
        localeTag: localeTag,
        body: body,
        partial: partial,
        combining: combining,
      ),
    );
    done++;
    report();
    return text;
  }

  if (chunks.length == 1) return run(chunks.single);
  var partials = <String>[
    for (final chunk in chunks) await run(chunk, partial: true),
  ];
  while (partials.length > 1) {
    final groups = <List<String>>[];
    var group = <String>[];
    var groupChars = 0;
    for (final partial in partials) {
      // At least two per group: a partial close to the chunk size must
      // still merge with a neighbour, or the rounds never shrink.
      if (group.length >= 2 && groupChars + partial.length > chunkChars) {
        groups.add(group);
        group = <String>[];
        groupChars = 0;
      }
      group.add(partial);
      groupChars += partial.length;
    }
    if (group.isNotEmpty) groups.add(group);
    if (groups.length == 1) {
      return run(
        partials
            .asMap()
            .entries
            .map((entry) => 'Part ${entry.key + 1}:\n${entry.value}')
            .join('\n\n'),
        combining: true,
      );
    }
    total += groups.length;
    partials = <String>[
      for (final entries in groups)
        await run(
          entries
              .asMap()
              .entries
              .map((entry) => 'Part ${entry.key + 1}:\n${entry.value}')
              .join('\n\n'),
          combining: true,
        ),
    ];
  }
  return partials.single;
}

/// Talks to the Gemini API over plain HTTPS — no SDK, so the Lite build
/// gains no dependency from this feature.
class GeminiSummaryClient {
  GeminiSummaryClient({http.Client? client})
    : _client = client ?? http.Client();
  final http.Client _client;

  static const _timeout = Duration(seconds: 120);

  /// Generates a summary of [document] in [localeTag] (the operating
  /// system's language). Long documents are summarized in parts and then
  /// combined; [onProgress] reports `(done, total)` requests.
  Future<String> summarize(
    LibraryDocument document, {
    required AiSummaryConfig config,
    required String localeTag,
    SummaryCancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async {
    if (!config.geminiReady) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    return summarizeInParts(
      document,
      localeTag: localeTag,
      chunkChars: 100000,
      generate: (prompt) => _generate(config, prompt, cancelToken),
      onProgress: onProgress,
    );
  }

  /// One prompt in, one answer out — the chat's path, sharing the same
  /// key handling, timeout and error mapping as summaries.
  Future<String> generateText(
    AiSummaryConfig config,
    String prompt, {
    SummaryCancelToken? cancelToken,
  }) async {
    if (!config.geminiReady) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    return _generate(config, prompt, cancelToken);
  }

  Future<String> _generate(
    AiSummaryConfig config,
    String prompt,
    SummaryCancelToken? cancelToken,
  ) async {
    cancelToken?.throwIfCancelled();
    final model = config.geminiModel.trim();
    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/$model:generateContent',
    );
    // Abortable, like the remote speech client: cancelling (or the
    // timeout) tears the request down instead of leaving the job
    // "running" until Google answers a question nobody wants anymore.
    final timedOut = Completer<void>();
    final timer = Timer(_timeout, () {
      if (!timedOut.isCompleted) timedOut.complete();
    });
    final request =
        http.AbortableRequest(
            'POST',
            uri,
            abortTrigger: Future.any<void>([
              timedOut.future,
              ?cancelToken?.whenCancelled,
            ]),
          )
          ..headers.addAll({
            'Content-Type': 'application/json',
            // Header, never the URL: keys in URLs end up in logs.
            'x-goog-api-key': config.geminiApiKey.trim(),
          })
          ..body = jsonEncode({
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': prompt},
                ],
              },
            ],
            'generationConfig': {'temperature': 0.2, 'maxOutputTokens': 4096},
          });
    http.Response response;
    try {
      // Race the exchange against cancel/timeout as well as aborting
      // it: a client that ignores the abort trigger must not hold the
      // job hostage either. The abandoned exchange's late result (or
      // error) is swallowed by Future.any.
      response = await Future.any<http.Response>([
        _client.send(request).then(http.Response.fromStream),
        if (cancelToken != null)
          cancelToken.whenCancelled.then<http.Response>(
            (_) => throw const SummaryException(SummaryFailure.cancelled),
          ),
        timedOut.future.then<http.Response>(
          (_) => throw const SummaryException(SummaryFailure.network),
        ),
      ]);
    } on SummaryException {
      rethrow;
    } on http.RequestAbortedException {
      // The abort trigger fired: which of the two it was decides the
      // failure the window explains.
      cancelToken?.throwIfCancelled();
      throw const SummaryException(SummaryFailure.network);
    } catch (_) {
      throw const SummaryException(SummaryFailure.network);
    } finally {
      timer.cancel();
    }
    cancelToken?.throwIfCancelled();
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const SummaryException(SummaryFailure.authentication);
    }
    if (response.statusCode == 429) {
      throw const SummaryException(SummaryFailure.quota);
    }
    if (response.statusCode != 200) {
      throw const SummaryException(SummaryFailure.provider);
    }
    final text = parseGeminiSummaryText(response.bodyBytes);
    if (text == null || text.trim().isEmpty) {
      throw const SummaryException(SummaryFailure.emptyResult);
    }
    return text.trim();
  }
}

/// Extracts the text of the first candidate, or null when the response has
/// none (blocked, truncated before any text, or malformed).
String? parseGeminiSummaryText(List<int> bodyBytes) {
  try {
    final decoded = jsonDecode(utf8.decode(bodyBytes));
    if (decoded is! Map) return null;
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final candidate = candidates.first as Map;
    if (candidate['finishReason'] == 'MAX_TOKENS') return null;
    final content = candidate['content'];
    if (content is! Map) return null;
    final parts = content['parts'];
    if (parts is! List) return null;
    final text = parts
        .whereType<Map>()
        .map((part) => part['text'])
        .whereType<String>()
        .join();
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}
