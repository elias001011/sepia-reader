import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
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
    : _client = client ?? http.Client(),
      _ownsClient = client == null;
  final http.Client _client;
  final bool _ownsClient;

  void close() {
    if (_ownsClient) _client.close();
  }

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

    /// Revalidated before every request this makes — each chunk and
    /// the combine step are separate sends, and consent revoked (or
    /// the mode/key changed) mid-document must stop the next one,
    /// not just the next job.
    Future<void> Function()? beforeSend,
  }) async {
    if (!config.geminiReady) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    return summarizeInParts(
      document,
      localeTag: localeTag,
      chunkChars: 100000,
      generate: (prompt) =>
          _generate(config, prompt, cancelToken, beforeSend: beforeSend),
      onProgress: onProgress,
    );
  }

  /// One prompt in, one answer out — the chat's path, sharing the same
  /// key handling, timeout and error mapping as summaries.
  Future<String> generateText(
    AiSummaryConfig config,
    String prompt, {
    SummaryCancelToken? cancelToken,
    Future<void> Function()? beforeSend,
  }) async {
    if (!config.geminiReady) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    return _generate(config, prompt, cancelToken, beforeSend: beforeSend);
  }

  /// Cache handles by content hash, shared across client instances:
  /// a new client is built per chat job, but the cache lives on
  /// Google's side for its TTL and must be reused across questions.
  /// Only the handle and expiry are kept — never the document or the
  /// key; the map key is a hash of model + key + prefix.
  static final _cacheHandles = <String, ({String name, DateTime expires})>{};

  /// Prefixes whose cache creation already failed as a cache
  /// failure (some models do not support explicit caching, and a
  /// free-tier key's cache-storage limit is zero, which creation
  /// reports as quota): remembered briefly so every question does
  /// not pay a doomed extra request before falling back.
  static final _cacheRefusedUntil = <String, DateTime>{};

  /// Below this, explicit caching cannot pay: the API minimum is a
  /// few thousand tokens and creation is a request of its own.
  static const _minCachePrefixChars = 16000;

  /// How long the document may sit in Google's context cache. One
  /// hour covers a reading session's questions; the consent text
  /// states this bound.
  static const _cacheTtl = Duration(hours: 1);

  /// Generates from a reusable [prefix] (instruction + full document)
  /// plus a per-question [suffix], holding the prefix in Gemini's
  /// explicit context cache (`cachedContents`) so repeat questions
  /// do not re-upload — or re-pay full input price for — the whole
  /// document.
  ///
  /// The cache is an optimization, never a dependency: a failure
  /// *of the cache* (unsupported model, expired handle, malformed
  /// creation answer) falls back to sending prefix + suffix in one
  /// plain request, which also still benefits from implicit caching
  /// because the shared prefix comes first. Quota *on creation* is
  /// a cache failure too: a free-tier key has a cache-storage limit
  /// of zero, so creation is refused with 429 while plain generation
  /// on the same key works fine — propagating it would break the
  /// chat for exactly the keys most likely to be used. If the quota
  /// was really the account's generation quota, the plain send
  /// meets it again and that failure propagates.
  ///
  /// A failure that is not the cache's — quota on generation,
  /// authentication, network, an empty result, cancellation —
  /// propagates instead: the plain retry would be a second paid
  /// generation headed for the same failure, and discarding a good
  /// handle (or marking the cache refused) over it would punish
  /// every later question for one transient error.
  Future<String> generateTextWithCachedPrefix(
    AiSummaryConfig config, {
    required String prefix,
    required String suffix,
    SummaryCancelToken? cancelToken,

    /// Revalidated before every request, cache creation included:
    /// creating the cache is itself a send of the whole document,
    /// so a revocation that lands before it must prevent it.
    Future<void> Function()? beforeSend,
  }) async {
    if (!config.geminiReady) {
      throw const SummaryException(SummaryFailure.notConfigured);
    }
    if (prefix.length < _minCachePrefixChars) {
      return _generate(
        config,
        prefix + suffix,
        cancelToken,
        beforeSend: beforeSend,
      );
    }
    final model = config.geminiModel.trim();
    final cacheKey = sha256
        .convert(utf8.encode('$model\n${config.geminiApiKey.trim()}\n$prefix'))
        .toString();
    final now = DateTime.now();
    // Refusal is the account/model's, not the document's: remember
    // it per key+model so the next document does not pay a doomed
    // creation request too.
    final refusalKey = sha256
        .convert(utf8.encode('$model\n${config.geminiApiKey.trim()}'))
        .toString();
    final refusedUntil = _cacheRefusedUntil[refusalKey];
    if (refusedUntil != null && refusedUntil.isAfter(now)) {
      return _generate(
        config,
        prefix + suffix,
        cancelToken,
        beforeSend: beforeSend,
      );
    }
    _cacheHandles.removeWhere((_, entry) => !entry.expires.isAfter(now));
    _cacheRefusedUntil.removeWhere((_, until) => !until.isAfter(now));
    var handle = _cacheHandles[cacheKey];
    if (handle != null && !handle.expires.isAfter(now)) {
      _cacheHandles.remove(cacheKey);
      handle = null;
    }
    if (handle == null) {
      try {
        handle = await _createCache(
          config,
          model,
          prefix,
          cancelToken,
          beforeSend: beforeSend,
        );
        _cacheHandles[cacheKey] = handle;
        _cacheRefusedUntil.remove(refusalKey);
      } on SummaryException catch (error) {
        // A cache failure falls back: the cache is an optimization,
        // never a dependency. Provider/quota refusal (a free-tier
        // key's zero cache-storage limit answers 429 here while
        // plain generation still works) or a cache-specific 403
        // must not kill a question the plain send can answer.
        // Cancellation and revoked/missing config propagate immediately;
        // transient network failures fall back without poisoning the
        // 10-minute refusal map.
        if (error.failure == SummaryFailure.cancelled ||
            error.failure == SummaryFailure.notConfigured) {
          rethrow;
        }
        if (error.failure != SummaryFailure.network) {
          _cacheRefusedUntil[refusalKey] = now.add(const Duration(minutes: 10));
        }
        return _generate(
          config,
          prefix + suffix,
          cancelToken,
          beforeSend: beforeSend,
        );
      }
    }
    try {
      return await _generate(
        config,
        suffix,
        cancelToken,
        cachedContent: handle.name,
        beforeSend: beforeSend,
      );
    } on SummaryException catch (error) {
      if (error.failure != SummaryFailure.provider) {
        // Quota/auth/network/empty/cancelled are the account's or
        // the connection's, not the cache's: a plain retry would
        // only burn a second paid generation, and the handle stays
        // good for the next question.
        rethrow;
      }
      // Expired/evicted handle or a cache the API no longer accepts:
      // forget it and answer the question the plain way.
      _cacheHandles.remove(cacheKey);
      // Remember the failure like a creation refusal, or every
      // question recreates a cache that fails the same way.
      _cacheRefusedUntil[refusalKey] = DateTime.now().add(
        const Duration(minutes: 10),
      );
      return _generate(
        config,
        prefix + suffix,
        cancelToken,
        beforeSend: beforeSend,
      );
    }
  }

  Future<({String name, DateTime expires})> _createCache(
    AiSummaryConfig config,
    String model,
    String prefix,
    SummaryCancelToken? cancelToken, {
    Future<void> Function()? beforeSend,
  }) async {
    final response = await _post(
      config,
      Uri.https('generativelanguage.googleapis.com', '/v1beta/cachedContents'),
      {
        // The cache API wants the model in models/<id> form, unlike
        // generateContent's path segment.
        'model': 'models/$model',
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': prefix},
            ],
          },
        ],
        'ttl': '${_cacheTtl.inSeconds}s',
        'displayName': 'sepia-document',
      },
      cancelToken,
      beforeSend: beforeSend,
    );
    _throwForStatus(response.statusCode);
    // A 200 with a malformed body (proxy error page, shape change)
    // is a cache failure like any other: the caller falls back to a
    // plain request instead of the question dying on a cast.
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw const SummaryException(SummaryFailure.provider);
    }
    final name = decoded is Map ? decoded['name'] : null;
    if (name is! String || name.isEmpty) {
      throw const SummaryException(SummaryFailure.provider);
    }
    final rawExpire = decoded is Map ? decoded['expireTime'] : null;
    final expireTime = rawExpire is String
        ? DateTime.tryParse(rawExpire)
        : null;
    final cap = DateTime.now().add(_cacheTtl);
    var expires = expireTime ?? cap;
    // Never use a handle past the consented hour, whatever the
    // server claims; shave a little so a question never races the
    // exact eviction moment.
    if (expires.isAfter(cap)) expires = cap;
    return (name: name, expires: expires.subtract(const Duration(minutes: 2)));
  }

  void _throwForStatus(int statusCode) {
    if (statusCode == 401 || statusCode == 403) {
      throw const SummaryException(SummaryFailure.authentication);
    }
    if (statusCode == 429) {
      throw const SummaryException(SummaryFailure.quota);
    }
    if (statusCode != 200) {
      throw const SummaryException(SummaryFailure.provider);
    }
  }

  Future<String> _generate(
    AiSummaryConfig config,
    String prompt,
    SummaryCancelToken? cancelToken, {
    String? cachedContent,
    Future<void> Function()? beforeSend,
  }) async {
    final model = config.geminiModel.trim();
    final response = await _post(
      config,
      Uri.https(
        'generativelanguage.googleapis.com',
        '/v1beta/models/$model:generateContent',
      ),
      {
        'cachedContent': ?cachedContent,
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': prompt},
            ],
          },
        ],
        'generationConfig': {'temperature': 0.2, 'maxOutputTokens': 4096},
      },
      cancelToken,
      beforeSend: beforeSend,
    );
    cancelToken?.throwIfCancelled();
    _throwForStatus(response.statusCode);
    final text = parseGeminiSummaryText(response.bodyBytes);
    if (text == null || text.trim().isEmpty) {
      throw const SummaryException(SummaryFailure.emptyResult);
    }
    return text.trim();
  }

  Future<http.Response> _post(
    AiSummaryConfig config,
    Uri uri,
    Map<String, Object?> body,
    SummaryCancelToken? cancelToken, {
    Future<void> Function()? beforeSend,
  }) async {
    cancelToken?.throwIfCancelled();
    // The one choke point every send passes — generation, cache
    // creation, plain fallback after a cache failure — so the
    // consent/config revalidation cannot be bypassed by a path
    // that forgot to check.
    await beforeSend?.call();
    cancelToken?.throwIfCancelled();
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
          ..body = jsonEncode(body);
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
    return response;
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
