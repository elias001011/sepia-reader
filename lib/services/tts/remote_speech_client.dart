import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../server_connection.dart';
import 'remote_speech_config.dart';
import 'tts_engine.dart';

class RemoteSpeechException implements Exception {
  const RemoteSpeechException(this.code, [this.status]);
  static const languageUnavailable = RemoteSpeechException(
    'server-language-unavailable',
  );
  final String code;
  final int? status;
  @override
  String toString() => 'TTS: $code${status == null ? '' : ' (HTTP $status)'}';
}

class SpeechRecording {
  const SpeechRecording(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;
}

typedef _ServerVoice = ({String id, String language});
typedef _ServerVoiceCatalog = ({List<TtsVoice> voices, List<String> languages});

/// Providers have fixed HTTPS origins; only the explicitly selected Sépia
/// server is user-addressable. Redirects never receive credentials.
class RemoteSpeechClient {
  RemoteSpeechClient(
    this.config, {
    http.Client? client,
    this.syncUrl = '',
    this.syncToken = '',
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;
  final RemoteSpeechConfig config;
  final String syncUrl, syncToken;
  final http.Client _client;
  final bool _ownsClient;
  _ServerVoice? _compatibleServerVoice;
  final List<String> _elevenLabsRequestIds = [];
  static const int _sessionSeed = 42;
  static const maxAudioBytes = 12 * 1024 * 1024;

  /// Clears stitched request continuity (when jumping to another chapter or
  /// starting a fresh playback session).
  void resetContinuity() => _elevenLabsRequestIds.clear();

  static String _normalizedLanguageCode(String language) =>
      language.replaceAll('_', '-').split('-').first.toLowerCase();

  Uri _azure(String path) {
    if (!RegExp(r'^[a-z0-9-]{2,40}$').hasMatch(config.region)) {
      throw const RemoteSpeechException('invalid-region');
    }
    return Uri.https('${config.region}.tts.speech.microsoft.com', path);
  }

  Uri _server(String path) {
    final uri = serverUri(
      config.serverUrl.isEmpty ? syncUrl : config.serverUrl,
      path,
    );
    if (uri == null || uri.hasQuery || uri.hasFragment) {
      throw const RemoteSpeechException('invalid-server');
    }
    return uri;
  }

  String get _serverToken => config.apiKey.isNotEmpty
      ? config.apiKey
      : config.serverUrl.isEmpty
      ? syncToken
      : '';
  Map<String, String> get _headers => switch (config.provider) {
    'azure' => {'Ocp-Apim-Subscription-Key': config.apiKey},
    'elevenlabs' => {'xi-api-key': config.apiKey},
    'sepia' => {
      if (_serverToken.isNotEmpty) 'Authorization': 'Bearer $_serverToken',
    },
    _ => throw const RemoteSpeechException('unknown-provider'),
  };

  void validate() {
    if (!config.consent) {
      throw const RemoteSpeechException('configure-remote-speech');
    }
    if (!{'azure', 'elevenlabs', 'sepia'}.contains(config.provider)) {
      throw const RemoteSpeechException('unknown-provider');
    }
    if (config.provider != 'sepia' && config.apiKey.trim().isEmpty) {
      throw const RemoteSpeechException('missing-api-key');
    }
    if (config.voice.isEmpty) {
      throw const RemoteSpeechException('missing-voice');
    }
    if (config.provider == 'azure') _azure('/');
    if (config.provider == 'sepia') _server('/api/tts/voices');
  }

  Future<({Uint8List bytes, Map<String, String> headers})> _requestWithHeaders(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
    Future<void>? abort,
    int limit = maxAudioBytes,
  }) async {
    final cancel = Completer<void>();
    var timedOut = false;
    final timer = Timer(const Duration(seconds: 90), () {
      timedOut = true;
      if (!cancel.isCompleted) cancel.complete();
    });
    final trigger = Future.any<void>([cancel.future, ?abort]);
    final request = http.AbortableRequest(method, uri, abortTrigger: trigger)
      ..followRedirects = false
      ..headers.addAll({..._headers, ...headers});
    if (body != null) request.bodyBytes = utf8.encode(body);
    try {
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        // Drain no provider error text: it may echo a private passage or key.
        await response.stream.listen((_) {}).cancel();
        throw RemoteSpeechException(switch (response.statusCode) {
          401 || 403 => 'authentication',
          429 => 'quota-or-busy',
          404 || 503 => 'unavailable',
          _ => 'request-failed',
        }, response.statusCode);
      }
      if ((response.contentLength ?? 0) > limit) {
        await response.stream.listen((_) {}).cancel();
        throw const RemoteSpeechException('response-too-large');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 90),
      )) {
        if (bytes.length + chunk.length > limit) {
          throw const RemoteSpeechException('response-too-large');
        }
        bytes.add(chunk);
      }
      return (bytes: bytes.takeBytes(), headers: response.headers);
    } on TimeoutException {
      throw const RemoteSpeechException('timeout');
    } on http.RequestAbortedException {
      if (timedOut) throw const RemoteSpeechException('timeout');
      rethrow;
    } on http.ClientException {
      throw const RemoteSpeechException('connection');
    } finally {
      timer.cancel();
      if (!cancel.isCompleted) cancel.complete();
    }
  }

  Future<Uint8List> _request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
    Future<void>? abort,
    int limit = maxAudioBytes,
  }) async => (await _requestWithHeaders(
    method,
    uri,
    headers: headers,
    body: body,
    abort: abort,
    limit: limit,
  )).bytes;

  Future<List<TtsVoice>> voices({Future<void>? abort}) async {
    if (!config.consent) {
      throw const RemoteSpeechException('configure-remote-speech');
    }
    try {
      if (config.provider == 'elevenlabs') {
        return await _elevenLabsVoices(abort);
      }
      if (config.provider == 'sepia') {
        return (await _serverVoiceCatalog(abort)).voices;
      }
      if (config.provider != 'azure') {
        throw const RemoteSpeechException('unknown-provider');
      }
      final decoded = jsonDecode(
        utf8.decode(
          await _request(
            'GET',
            _azure('/cognitiveservices/voices/list'),
            abort: abort,
            limit: 2 * 1024 * 1024,
          ),
        ),
      );
      return [
        for (final voice in decoded as List)
          TtsVoice(
            id: voice['ShortName'] as String,
            name:
                voice['DisplayName'] as String? ?? voice['ShortName'] as String,
            locale: voice['Locale'] as String,
          ),
      ];
    } on RemoteSpeechException {
      rethrow;
    } on http.RequestAbortedException {
      rethrow;
    } catch (_) {
      throw const RemoteSpeechException('invalid-voice-list');
    }
  }

  Future<_ServerVoiceCatalog> _serverVoiceCatalog(Future<void>? abort) async {
    final bytes = await _request(
      'GET',
      _server('/api/tts/voices'),
      abort: abort,
      limit: 2 * 1024 * 1024,
    );
    try {
      final decoded = jsonDecode(utf8.decode(bytes)) as Map;
      if (decoded['enabled'] != true) {
        throw const RemoteSpeechException('server-tts-disabled');
      }
      return (
        voices: [
          for (final voice in decoded['voices'] as List)
            TtsVoice(
              id: (voice['voice_id'] ?? voice['id']) as String,
              name: voice['name'] as String,
              locale: (voice['locale'] ?? config.language) as String,
            ),
        ],
        languages: (decoded['languages'] as List?)?.cast<String>() ?? const [],
      );
    } on RemoteSpeechException {
      rethrow;
    } catch (_) {
      throw const RemoteSpeechException('invalid-voice-list');
    }
  }

  Future<Uint8List> _synthesizeOnServer(
    String text,
    double speed,
    Future<void>? abort,
  ) async {
    final preferred = (
      id: config.voice,
      language: _normalizedLanguageCode(config.language),
    );
    final current = _compatibleServerVoice ?? preferred;
    Future<Uint8List> request(_ServerVoice voice) async {
      // Skipping, pausing, or changing speed can overlap briefly with an
      // abandoned server synthesis still finishing its last ONNX chunk.
      // Retry 429 tts-busy a few times with short backoff before failing.
      const backoffMs = [350, 700, 1200];
      for (var attempt = 0; ; attempt++) {
        try {
          return await _request(
            'POST',
            _server('/api/tts/speech'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'audio/wav',
            },
            body: jsonEncode({
              'text': text,
              'voice': voice.id,
              'language': voice.language,
              'speed': speed,
            }),
            abort: abort,
          );
        } on RemoteSpeechException catch (error) {
          if (error.status != 429 || attempt >= backoffMs.length) rethrow;
          var aborted = false;
          if (abort != null) {
            await Future.any<void>([
              Future<void>.delayed(Duration(milliseconds: backoffMs[attempt])),
              abort.then((_) => aborted = true),
            ]);
          } else {
            await Future<void>.delayed(
              Duration(milliseconds: backoffMs[attempt]),
            );
          }
          if (aborted) throw const RemoteSpeechException('aborted');
        }
      }
    }

    try {
      return await request(current);
    } on RemoteSpeechException catch (error) {
      if (error.status != 400) rethrow;
      // Another device can activate a model with different voices or languages.
      // Refresh only on rejection and keep the saved preference for later.
      final catalog = await _serverVoiceCatalog(abort);
      if (catalog.voices.isEmpty) rethrow;
      final languages = catalog.languages.map(_normalizedLanguageCode);
      final language = preferred.language;
      if (languages.isNotEmpty && !languages.contains(language)) {
        throw RemoteSpeechException.languageUnavailable;
      }
      final voice =
          catalog.voices
              .where((voice) => voice.id == preferred.id)
              .firstOrNull ??
          catalog.voices
              .where(
                (voice) => _normalizedLanguageCode(voice.locale) == language,
              )
              .firstOrNull ??
          catalog.voices.first;
      final compatible = (id: voice.id, language: language);
      if (compatible == current) rethrow;
      final bytes = await request(compatible);
      _compatibleServerVoice = compatible == preferred ? null : compatible;
      return bytes;
    }
  }

  Future<List<TtsVoice>> _elevenLabsVoices(Future<void>? abort) async {
    final voices = <String, TtsVoice>{};
    final seenTokens = <String>{};
    String? token;
    do {
      final page = jsonDecode(
        utf8.decode(
          await _request(
            'GET',
            Uri.https('api.elevenlabs.io', '/v2/voices', {
              'page_size': '100',
              'include_total_count': 'false',
              'sort': 'name',
              'next_page_token': ?token,
            }),
            abort: abort,
            limit: 4 * 1024 * 1024,
          ),
        ),
      ) as Map;
      for (final voice in page['voices'] as List) {
        final id = voice['voice_id'] as String;
        voices[id] = TtsVoice(
          id: id,
          name: voice['name'] as String? ?? id,
          locale: voice['labels']?['language'] as String? ?? '',
        );
      }
      token = page['has_more'] == true
          ? page['next_page_token'] as String?
          : null;
      if (token != null && !seenTokens.add(token)) {
        throw const RemoteSpeechException('invalid-voice-list');
      }
    } while (token != null && token.isNotEmpty);
    return voices.values.toList(growable: false);
  }

  Future<Map<String, dynamic>> serverModels({
    String? action,
    String? model,
  }) async {
    if (config.provider != 'sepia') {
      throw const RemoteSpeechException('invalid-server');
    }
    final data = await _request(
      action == null ? 'GET' : 'PUT',
      _server('/api/tts/manage'),
      headers: action == null ? const {} : {'Content-Type': 'application/json'},
      body: action == null
          ? null
          : jsonEncode({'action': action, 'model': ?model}),
      limit: 32 * 1024,
    );
    final decoded = jsonDecode(utf8.decode(data));
    if (decoded is! Map<String, dynamic> ||
        decoded['models'] is! List ||
        (decoded['models'] as List).any(
          (model) =>
              model is! Map ||
              model['id'] is! String ||
              model['name'] is! String ||
              model['bytes'] is! int ||
              (model['voices'] != null && model['voices'] is! List),
        )) {
      throw const RemoteSpeechException('invalid-voice-list');
    }
    return decoded;
  }

  Future<void> enableServer() async {
    if (config.provider != 'sepia' || !config.consent) {
      throw const RemoteSpeechException('configure-remote-speech');
    }
    await _request(
      'PUT',
      _server('/api/server-config'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'ttsEnabled': true}),
      limit: 8192,
    );
  }

  Future<SpeechRecording> synthesize(
    String text,
    double speed, {
    Future<void>? abort,
    String? previousText,
    String? nextText,
  }) async {
    validate();
    final maxChars = config.provider == 'sepia' ? 1200 : 3000;
    if (text.trim().isEmpty || text.length > maxChars) {
      throw const RemoteSpeechException('invalid-text');
    }
    final bytes = config.provider == 'sepia'
        ? await _synthesizeOnServer(text, speed, abort)
        : await _synthesizeInCloud(
            text,
            speed,
            abort,
            previousText: previousText,
            nextText: nextText,
          );
    final wav =
        bytes.length > 12 &&
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WAVE';
    final mp3 =
        bytes.length > 3 &&
        (ascii.decode(bytes.sublist(0, 3), allowInvalid: true) == 'ID3' ||
            (bytes[0] == 0xff && bytes[1] & 0xe0 == 0xe0));
    if (!wav && !mp3) throw const RemoteSpeechException('invalid-audio');
    return SpeechRecording(bytes, wav ? 'audio/wav' : 'audio/mpeg');
  }

  static String? _trimContext(
    String? value, {
    required bool fromEnd,
    int max = 360,
  }) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length <= max) return trimmed;
    return fromEnd
        ? trimmed.substring(trimmed.length - max)
        : trimmed.substring(0, max);
  }

  Future<Uint8List> _synthesizeInCloud(
    String text,
    double speed,
    Future<void>? abort, {
    String? previousText,
    String? nextText,
  }) async {
    final Uri uri;
    final Map<String, String> headers;
    final String body;
    if (config.provider == 'azure') {
      uri = _azure('/cognitiveservices/v1');
      headers = {
        'Content-Type': 'application/ssml+xml',
        'X-Microsoft-OutputFormat': 'audio-24khz-48kbitrate-mono-mp3',
        'User-Agent': 'SepiaReader',
      };
      String xml(String value) =>
          const HtmlEscape(HtmlEscapeMode.attribute).convert(value);
      final paragraphs = text
          .split(RegExp(r'\n\s*\n'))
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .map(xml)
          .join('<break time="350ms"/>');
      body =
          '<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="${xml(config.language)}"><voice name="${xml(config.voice)}"><prosody rate="${((speed - 1) * 100).round()}%">$paragraphs</prosody></voice></speak>';
      return _request('POST', uri, headers: headers, body: body, abort: abort);
    }
    uri = Uri.https(
      'api.elevenlabs.io',
      '/v1/text-to-speech/${Uri.encodeComponent(config.voice)}',
      {'output_format': 'mp3_44100_128'},
    );
    headers = {'Content-Type': 'application/json', 'Accept': 'audio/mpeg'};
    final prev = _trimContext(previousText, fromEnd: true, max: 400);
    final next = _trimContext(nextText, fromEnd: false, max: 300);
    final supportsRequestStitching = !config.model.contains('v3');
    final payload = <String, Object>{
      'text': text,
      'model_id': config.model,
      // Only models that document an explicit language accept this field;
      // Multilingual v2 detects it from the text and others reject it.
      if (config.model.contains('v2_5') || config.model.contains('v3'))
        'language_code': _normalizedLanguageCode(config.language),
      // Keep voice settings stable across chunks so expressive generative
      // models do not spontaneously swap speaker persona between lines.
      'voice_settings': {
        'speed': speed,
        'stability': 0.65,
        'similarity_boost': 0.80,
        'style': 0.0,
      },
      if (supportsRequestStitching) 'seed': _sessionSeed,
      if (supportsRequestStitching && _elevenLabsRequestIds.isNotEmpty)
        'previous_request_ids': List<String>.of(_elevenLabsRequestIds),
      'previous_text': ?prev,
      'next_text': ?next,
    };
    body = jsonEncode(payload);
    final result = await _requestWithHeaders(
      'POST',
      uri,
      headers: headers,
      body: body,
      abort: abort,
    );
    final requestId = result.headers['request-id'];
    if (requestId != null && requestId.isNotEmpty) {
      _elevenLabsRequestIds.add(requestId);
      while (_elevenLabsRequestIds.length > 3) {
        _elevenLabsRequestIds.removeAt(0);
      }
    }
    return result.bytes;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
