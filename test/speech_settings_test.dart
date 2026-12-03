import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/app_settings.dart';
import 'package:sepia_reader/models/reading_voice.dart';
import 'package:sepia_reader/screens/speech_settings_sheet.dart';
import 'package:sepia_reader/services/tts/reading_voice_engines.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:sepia_reader/widgets/sheet_scaffold.dart';

import 'support/offline_updates.dart';

void main() {
  for (final supportsPitch in [true, false]) {
    testWidgets('speech controls fit narrow screens; pitch=$supportsPitch', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'sepia.settings.v1': jsonEncode(
          AppSettings(
            localeCode: 'pt_BR',
            ttsEngine: supportsPitch ? 'system' : 'remote',
          ).toJson(),
        ),
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('flutter_tts');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'getVoices'
            ? [
                {'name': 'Locutora teste', 'locale': 'pt-BR'},
              ]
            : 1,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      ReadingVoice? previewed;
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('pt', 'BR'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAppSheet<bool>(
                  context: context,
                  builder: (_) => SpeechSettingsSheet(
                    controller: controller,
                    documentId: 'reading',
                    engines: ReadingVoiceEngines(
                      settings: () => controller.settings,
                      remoteStore: controller.remoteSpeech,
                    ),
                    initial: null,
                    onPreview: (voice) async => previewed = voice,
                    onStopPreview: () async {},
                  ),
                ),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Velocidade'), findsOneWidget);
      expect(find.text('Tom'), supportsPitch ? findsOneWidget : findsNothing);
      expect(find.byType(Slider), findsNWidgets(supportsPitch ? 2 : 1));
      final slider = tester.widget<Slider>(find.byType(Slider).first);
      slider.onChanged!(1.5);
      await tester.pump();
      expect(find.text('1.50x'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (supportsPitch) {
        final picker = find.text('Escolher automaticamente');
        await tester.ensureVisible(picker);
        await tester.pumpAndSettle();
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('pt-BR · Locutora teste'));
        await tester.pumpAndSettle();
        final preview = find.text('Ouvir uma amostra');
        await tester.ensureVisible(preview);
        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(previewed?.voiceId, 'Locutora teste::pt-BR');
        expect(previewed?.rate, 1.5);
      }
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(controller.settings.ttsRate, 1);
      final saved = await controller.loadReadingVoice('reading');
      expect(saved?.rate, 1.5);
      if (supportsPitch) expect(saved?.voiceId, 'Locutora teste::pt-BR');
      expect(await controller.loadReadingVoice('another-document'), isNull);
      await controller.saveReadingVoice('reading', null);
      expect(await controller.loadReadingVoice('reading'), isNull);
      expect(find.byType(SpeechSettingsSheet), findsNothing);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }
}
