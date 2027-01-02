import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/services/tts/remote_speech_client.dart';
import 'package:sepia_reader/services/tts/remote_speech_config.dart';

Uint8List testWav([int mark = 0]) {
  final bytes = Uint8List(48);
  bytes.setRange(0, 4, ascii.encode('RIFF'));
  bytes.setRange(8, 12, ascii.encode('WAVE'));
  bytes.last = mark;
  return bytes;
}

void main() {
  for (final language in ['pt-BR', 'en-US']) {
    test('Sépia follows model changes without changing $language', () async {
      var tinyVoca = false;
      var catalogRequests = 0;
      final requested = <(String, String)>[];
      final client = RemoteSpeechClient(
        RemoteSpeechConfig(
          provider: 'sepia',
          serverUrl: 'https://example.org',
          voice: 'M2',
          language: language,
          consent: true,
        ),
        client: MockClient((request) async {
          final voice = tinyVoca ? 'F' : 'M2';
          if (request.url.path == '/api/tts/voices') {
            catalogRequests++;
            return http.Response(
              jsonEncode({
                'enabled': true,
                'languages': tinyVoca ? ['pt'] : ['en', 'pt'],
                'voices': [
                  {'id': voice, 'name': voice, 'locale': 'pt-BR'},
                ],
              }),
              200,
            );
          }
          expect(request.url.path, '/api/tts/speech');
          final body = jsonDecode(request.body);
          final selection = (
            body['voice'] as String,
            body['language'] as String,
          );
          requested.add(selection);
          if (selection.$1 != voice || (tinyVoca && selection.$2 != 'pt')) {
            return http.Response('{"error":"invalid-voice-or-language"}', 400);
          }
          return http.Response.bytes(testWav(), 200);
        }),
      );

      final locale = language.split('-').first;
      await client.synthesize('First passage', 1);
      tinyVoca = true;
      if (locale == 'pt') {
        await client.synthesize('Próximo trecho', 1);
        await client.synthesize('Outro trecho', 1);
      } else {
        await expectLater(
          client.synthesize('Next passage', 1),
          throwsA(same(RemoteSpeechException.languageUnavailable)),
        );
      }
      tinyVoca = false;
      await client.synthesize('Final passage', 1);
      expect(catalogRequests, locale == 'pt' ? 2 : 1);
      expect(requested, [
        ('M2', locale),
        ('M2', locale),
        if (locale == 'pt') ...[('F', 'pt'), ('F', 'pt'), ('F', 'pt')],
        ('M2', locale),
      ]);
      expect(client.config.voice, 'M2');
      expect(client.config.language, language);
    });
  }

  test(
    'Azure sends escaped prose in SSML with fixed origin and speed',
    () async {
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(apiKey: 'private-key', consent: true),
        client: MockClient((request) async {
          expect(request.url.host, 'brazilsouth.tts.speech.microsoft.com');
          expect(request.followRedirects, isFalse);
          expect(request.headers['Ocp-Apim-Subscription-Key'], 'private-key');
          expect(request.body, contains('A &amp; B &lt;tag&gt;'));
          expect(request.body, contains('rate="25%"'));
          expect(request.headers['Content-Type'], 'application/ssml+xml');
          return http.Response.bytes(testWav(), 200);
        }),
      );
      expect(
        (await client.synthesize('A & B <tag>', 1.25)).mimeType,
        'audio/wav',
      );
    },
  );
  test('ElevenLabs uses header auth, explicit model, stable settings and stitches continuity', () async {
    final payloads = <Map<String, dynamic>>[];
    var seq = 0;
    final client = RemoteSpeechClient(
      const RemoteSpeechConfig(
        provider: 'elevenlabs',
        voice: 'voice-id',
        apiKey: 'eleven-secret',
        consent: true,
      ),
      client: MockClient((request) async {
        expect(request.url.host, 'api.elevenlabs.io');
        expect(request.url.path, '/v1/text-to-speech/voice-id');
        expect(request.headers['xi-api-key'], 'eleven-secret');
        expect(request.url.toString(), isNot(contains('secret')));
        payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response.bytes(
          testWav(),
          200,
          headers: {'request-id': 'req-${++seq}'},
        );
      }),
    );
    await client.synthesize('Olá…', 1.1, nextText: 'Tudo bem?');
    await client.synthesize('Tudo bem?', 1.1, previousText: 'Olá…');
    expect(payloads[0], {
      'text': 'Olá…',
      'model_id': 'eleven_multilingual_v2',
      'voice_settings': {
        'speed': 1.1,
        'stability': 0.65,
        'similarity_boost': 0.80,
        'style': 0.0,
      },
      'seed': 42,
      'next_text': 'Tudo bem?',
    });
    expect(payloads[1]['previous_request_ids'], ['req-1']);
    expect(payloads[1]['previous_text'], 'Olá…');
  });
  test('ElevenLabs models without explicit language support omit it', () async {
    final client = RemoteSpeechClient(
      const RemoteSpeechConfig(
        provider: 'elevenlabs',
        voice: 'voice-id',
        model: 'eleven_flash_v2',
        apiKey: 'key',
        consent: true,
        language: 'pt-BR',
      ),
      client: MockClient((request) async {
        expect(jsonDecode(request.body), isNot(contains('language_code')));
        return http.Response.bytes(testWav(), 200);
      }),
    );
    await client.synthesize('Texto', 1);
  });
  test('ElevenLabs lists all pages of account voices', () async {
    final tokens = <String?>[];
    final client = RemoteSpeechClient(
      const RemoteSpeechConfig(
        provider: 'elevenlabs',
        apiKey: 'key',
        consent: true,
      ),
      client: MockClient((request) async {
        expect(request.url.path, '/v2/voices');
        expect(request.headers['xi-api-key'], 'key');
        final token = request.url.queryParameters['next_page_token'];
        tokens.add(token);
        return http.Response(
          jsonEncode({
            'voices': [
              {
                'voice_id': 'ana',
                'name': 'Ana',
                'labels': {'language': 'pt'},
              },
              if (token != null) {'voice_id': 'bruno', 'name': 'Bruno'},
            ],
            'has_more': token == null,
            'next_page_token': token == null ? 'page-2' : null,
          }),
          200,
        );
      }),
    );
    final voices = await client.voices();
    expect(tokens, [null, 'page-2']);
    expect(voices.map((voice) => voice.name), ['Ana', 'Bruno']);
    expect(voices.first.locale, 'pt');
  });

  test(
    'server model administration reuses only the selected server token',
    () async {
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(provider: 'sepia'),
        syncUrl: 'https://sepia.example.org',
        syncToken: 'peer-token',
        client: MockClient((request) async {
          expect(request.method, 'PUT');
          expect(request.url.path, '/api/tts/manage');
          expect(request.headers['Authorization'], 'Bearer peer-token');
          expect(jsonDecode(request.body), {
            'action': 'install',
            'model': 'tiny-voca',
          });
          return http.Response(
            '{"models":[{"id":"tiny-voca","name":"tiny-voca","bytes":21400000,"voices":["F","M"]}]}',
            200,
          );
        }),
      );
      final result = await client.serverModels(
        action: 'install',
        model: 'tiny-voca',
      );
      expect((result['models'] as List).single['voices'], ['F', 'M']);
    },
  );
  test('ElevenLabs supported models receive language without inventing voice locales', () async {
    final client = RemoteSpeechClient(
      const RemoteSpeechConfig(
        provider: 'elevenlabs',
        voice: 'voice-id',
        model: 'eleven_flash_v2_5',
        apiKey: 'key',
        consent: true,
        language: 'pt-BR',
      ),
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'voices': [
                {'voice_id': 'voice-id', 'name': 'Voice', 'labels': {}},
              ],
            }),
            200,
          );
        }
        expect(jsonDecode(request.body)['language_code'], 'pt');
        return http.Response.bytes(testWav(), 200);
      }),
    );
    await client.synthesize('Texto', 1);
    expect((await client.voices()).single.locale, isEmpty);
  });
  test(
    'custom server never inherits credentials belonging to the sync origin',
    () async {
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(
          provider: 'sepia',
          serverUrl: 'https://tts.example.org',
          voice: 'M2',
          consent: true,
        ),
        syncUrl: 'https://library.example.org',
        syncToken: 'sync-secret',
        client: MockClient((request) async {
          expect(request.url.host, 'tts.example.org');
          expect(request.headers.containsKey('Authorization'), isFalse);
          return http.Response.bytes(testWav(), 200);
        }),
      );
      await client.synthesize('Texto', 1);
    },
  );
  test(
    'inherited server uses current sync token without enabling sync',
    () async {
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(provider: 'sepia', voice: 'M2', consent: true),
        syncUrl: 'https://library.example.org/base',
        syncToken: 'sync-secret',
        client: MockClient((request) async {
          expect(request.url.path, '/base/api/tts/speech');
          expect(request.headers['Authorization'], 'Bearer sync-secret');
          expect(jsonDecode(request.body)['voice'], 'M2');
          return http.Response.bytes(testWav(), 200);
        }),
      );
      await client.synthesize('Texto', 1);
    },
  );
  test('no consent means no network request', () async {
    var requests = 0;
    final client = RemoteSpeechClient(
      const RemoteSpeechConfig(apiKey: 'key'),
      client: MockClient((_) async {
        requests++;
        return http.Response('', 200);
      }),
    );
    await expectLater(
      client.synthesize('Texto', 1),
      throwsA(isA<RemoteSpeechException>()),
    );
    await expectLater(client.voices(), throwsA(isA<RemoteSpeechException>()));
    expect(requests, 0);
  });
  test('quota, redirects, unexpected formats and huge bodies fail without provider text', () async {
    for (final status in [401, 403, 429, 302, 503, 200]) {
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(apiKey: 'key', consent: true),
        client: MockClient(
          (_) async => http.Response(
            'private-key and private passage',
            status,
            headers: {'location': 'https://other.example/'},
          ),
        ),
      );
      await expectLater(
        client.synthesize('Private text', 1),
        throwsA(
          isA<RemoteSpeechException>().having(
            (e) => e.toString(),
            'redacted error',
            isNot(contains('private')),
          ),
        ),
      );
    }
    final huge = RemoteSpeechClient(
      const RemoteSpeechConfig(apiKey: 'key', consent: true),
      client: MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          const Stream.empty(),
          200,
          contentLength: RemoteSpeechClient.maxAudioBytes + 1,
        ),
      ),
    );
    await expectLater(
      huge.synthesize('Text', 1),
      throwsA(isA<RemoteSpeechException>()),
    );
  });
  test(
    'provider voice lists are fetched explicitly and retain stable ids',
    () async {
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(apiKey: 'key', consent: true),
        client: MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/cognitiveservices/voices/list');
          return http.Response(
            jsonEncode([
              {
                'ShortName': 'pt-BR-AntonioNeural',
                'DisplayName': 'Antonio',
                'Locale': 'pt-BR',
              },
            ]),
            200,
          );
        }),
      );
      expect((await client.voices()).single.id, 'pt-BR-AntonioNeural');
    },
  );
}
