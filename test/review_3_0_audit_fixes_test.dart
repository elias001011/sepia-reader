import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/app.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/services/ai/document_chat.dart';
import 'package:sepia_reader/services/document_sections.dart';
import 'package:sepia_reader/services/tts/remote_speech_client.dart';
import 'package:sepia_reader/services/tts/remote_speech_config.dart';
import 'package:sepia_reader/services/tts/system_tts_engine.dart';
import 'package:sepia_reader/services/tts/tts_engine.dart';
import 'package:sepia_reader/services/tts/tts_playback.dart';
import 'package:sepia_reader/theme/sepia_theme.dart';
import 'package:sepia_reader/widgets/markdown_view.dart';
import 'package:sepia_reader/widgets/sheet_scaffold.dart';

class _CoalescingRecordingEngine extends TtsEngine {
  final List<({String text, String? previousText, String? nextText})> spoken =
      [];

  @override
  String get label => 'recording-cloud';

  @override
  int get utteranceLimit => 90;

  @override
  bool get coalesceShortParagraphs => true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<TtsVoice>> availableVoices() async => const [];

  @override
  Future<void> prepare() async {}

  @override
  Future<void> configure({
    String? voiceId,
    required double rate,
    required double pitch,
  }) async {}

  @override
  Future<void> speak(String text) => speakWithContext(text);

  @override
  Future<void> speakWithContext(
    String text, {
    String? previousText,
    String? nextText,
  }) async {
    spoken.add((text: text, previousText: previousText, nextText: nextText));
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> release() async {}
}

void main() {
  testWidgets('SheetScaffold.list virtualizes long lists lazily on frame 1', (
    tester,
  ) async {
    final built = <int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: SheetScaffold.list(
              title: 'Muitas opções',
              itemCount: 200,
              itemExtent: 48,
              itemBuilder: (context, index) {
                built.add(index);
                return SizedBox(height: 48, child: Text('Opção $index'));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(built, isNotEmpty);
    expect(built.length, lessThan(40));
  });

  test('AppSettings and ScaledTextScaler implement structural equality', () {
    final a = AppSettings(
      readerFont: 'Inter',
      readerFontSize: 22,
      settingsUpdatedAt: DateTime.utc(2026, 8, 27, 12, 0),
    );
    final b = AppSettings(
      readerFont: 'Inter',
      readerFontSize: 22,
      settingsUpdatedAt: DateTime.utc(2026, 8, 27, 12, 0),
    );
    final c = a.copyWith(readerFontSize: 24);
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));

    const s1 = ScaledTextScaler(TextScaler.noScaling, 1.25);
    const s2 = ScaledTextScaler(TextScaler.noScaling, 1.25);
    const s3 = ScaledTextScaler(TextScaler.noScaling, 1.5);
    expect(s1, equals(s2));
    expect(s1.hashCode, equals(s2.hashCode));
    expect(s1, isNot(equals(s3)));
  });

  test('SepiaSyntaxHighlighter uses dark token colors on Solarized Dark paper', () {
    // Solarized Dark text (#93A1A1) has luminance ~0.35 (< 0.5), so without
    // an explicit background-derived isDark flag it mistakenly picked dark
    // light-mode tokens on a dark #002B36 background.
    final highlighter = SepiaSyntaxHighlighter(
      baseColor: const Color(0xFF93A1A1),
      isDark: true,
    );
    final span = highlighter.format('void main() {\n  final x = "hello";\n}');
    final colors = <Color>[];
    void collect(InlineSpan s) {
      if (s is TextSpan) {
        if (s.style?.color != null) colors.add(s.style!.color!);
        s.children?.forEach(collect);
      }
    }

    collect(span);
    final highlighted = colors.where((c) => c != const Color(0xFF93A1A1));
    expect(highlighted, isNotEmpty);
    // All highlighted tokens on a dark paper must stay bright (high luminance).
    for (final color in highlighted) {
      expect(color.computeLuminance(), greaterThan(0.45));
    }
    // Repeated call returns cached TextSpan instance.
    expect(
      identical(
        highlighter.format('void main() {\n  final x = "hello";\n}'),
        span,
      ),
      isTrue,
    );
  });

  test('editableSectionsOf ignores # headings inside fenced code blocks', () {
    const content = '''
# Real Chapter 1

Intro text.

```python
# This is a Python comment, not a heading
## Also a comment
```

~~~bash
# Shell comment
~~~

# Real Chapter 2

Closing text.
''';
    final sections = editableSectionsOf(content);
    expect(sections.map((s) => s.title).toList(), [
      'Real Chapter 1',
      'Real Chapter 2',
    ]);
  });

  test('excerptSurroundings locates formatted Markdown selections', () {
    const content =
        'Before context here. '
        'She spoke **very softly** near the *old harbor* [by the pier](https://example.com). '
        'After context continues here.';
    final window = excerptSurroundings(
      content,
      'She spoke very softly near the old harbor by the pier',
      maxChars: 200,
    );
    expect(window, isNotNull);
    expect(window, contains('Before context here.'));
    expect(window, contains('After context continues here.'));
  });

  test(
    'TtsPlaybackController coalesces short paragraphs and passes context',
    () async {
      final engine = _CoalescingRecordingEngine();
      final controller = TtsPlaybackController(engine: engine);
      addTearDown(controller.dispose);
      final now = DateTime.utc(2026, 8, 27);
      final doc = LibraryDocument(
        id: 'd1',
        title: 'Dialogo',
        extension: 'md',
        content:
            'Primeira fala curta.\n\nSegunda fala curta.\n\n'
            'Terceiro parágrafo separado para formar a segunda peça completa.',
        createdAt: now,
        updatedAt: now,
      );
      final section = DocumentSection(
        title: 'Tudo',
        level: 0,
        startChunk: 0,
        endChunk: chunksForDocument(doc).length,
      );
      final result = await controller.start(
        document: doc,
        section: section,
        voiceId: null,
        rate: 1.0,
        pitch: 1.0,
      );
      expect(result, TtsStartResult.playing);
      // Wait for playback loop to finish speaking all pieces.
      for (var i = 0; i < 20 && controller.isActive; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(engine.spoken.length, 2);
      expect(
        engine.spoken[0].text,
        'Primeira fala curta.\n\nSegunda fala curta.',
      );
      expect(engine.spoken[0].previousText, isNull);
      expect(engine.spoken[0].nextText, contains('Terceiro parágrafo'));
      expect(
        engine.spoken[1].previousText,
        'Primeira fala curta.\n\nSegunda fala curta.',
      );
      expect(engine.spoken[1].nextText, isNull);
    },
  );

  test(
    'RemoteSpeechClient normalizes pt_BR and stitches ElevenLabs continuity',
    () async {
      final payloads = <Map<String, dynamic>>[];
      var callCount = 0;
      final client = RemoteSpeechClient(
        const RemoteSpeechConfig(
          provider: 'elevenlabs',
          apiKey: 'test-key',
          voice: 'voice-1',
          model: 'eleven_flash_v2_5',
          language: 'pt_BR',
          consent: true,
        ),
        client: MockClient((request) async {
          callCount++;
          payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response.bytes(
            Uint8List.fromList([
              0x49,
              0x44,
              0x33,
              0x03,
              0x00,
              0x00,
              0x00,
              0x00,
              0x00,
              0x00,
              0xFF,
              0xFB,
              0x90,
              0x64,
              0x00,
              0x00,
            ]),
            200,
            headers: {
              'content-type': 'audio/mpeg',
              'request-id': 'req-$callCount',
            },
          );
        }),
      );
      addTearDown(client.close);

      await client.synthesize('Linha um.', 1.0, nextText: 'Linha dois.');
      await client.synthesize('Linha dois.', 1.0, previousText: 'Linha um.');

      expect(payloads[0]['language_code'], 'pt');
      expect(payloads[0]['next_text'], 'Linha dois.');
      expect(payloads[0]['seed'], 42);
      expect(payloads[0]['voice_settings']['stability'], 0.65);
      expect(payloads[1]['previous_request_ids'], ['req-1']);
      expect(payloads[1]['previous_text'], 'Linha um.');
    },
  );

  test('RemoteSpeechClient retries HTTP 429 for sepia server TTS', () async {
    var attempts = 0;
    final client = RemoteSpeechClient(
      const RemoteSpeechConfig(
        provider: 'sepia',
        serverUrl: 'http://127.0.0.1:8080',
        voice: 'M2',
        language: 'pt',
        consent: true,
      ),
      client: MockClient((request) async {
        if (request.url.path == '/api/tts/voices') {
          return http.Response(
            jsonEncode({
              'voices': [
                {'id': 'M2', 'name': 'M2', 'locale': 'pt'},
              ],
              'languages': ['pt'],
            }),
            200,
          );
        }
        attempts++;
        if (attempts == 1) {
          return http.Response('busy', 429, headers: {'retry-after': '0'});
        }
        final wav = Uint8List(48);
        wav.setRange(0, 4, 'RIFF'.codeUnits);
        wav.setRange(8, 12, 'WAVE'.codeUnits);
        return http.Response.bytes(
          wav,
          200,
          headers: {'content-type': 'audio/wav'},
        );
      }),
    );
    addTearDown(client.close);

    final audio = await client.synthesize('Olá mundo.', 1.0);
    expect(attempts, 2);
    expect(audio.bytes, isNotEmpty);
  });

  test(
    'SystemTtsEngine reports unsupported on Linux and supported on Android',
    () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        expect(SystemTtsEngine.isSupportedOnPlatform, isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        expect(SystemTtsEngine.isSupportedOnPlatform, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test(
    'AMOLED theme keeps pure black surfaces with hairline overlay borders',
    () {
      final theme = buildSepiaTheme(
        const AppSettings(amoledTheme: true),
        Brightness.dark,
      );
      expect(theme.scaffoldBackgroundColor, Colors.black);
      expect(theme.bottomSheetTheme.shape, isA<RoundedRectangleBorder>());
      final sheetShape =
          theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
      expect(sheetShape.side, isNot(BorderSide.none));
      final dialogShape = theme.dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialogShape.side, isNot(BorderSide.none));
      final menuShape = theme.popupMenuTheme.shape! as RoundedRectangleBorder;
      expect(menuShape.side, isNot(BorderSide.none));
    },
  );
}
