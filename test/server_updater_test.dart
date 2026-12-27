import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/screens/server_update_section.dart';
import 'package:sepia_reader/services/server_updater.dart';
import 'package:sepia_reader/services/update_checker.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  group('ServerUpdater', () {
    test('lê versão e capacidade do healthz', () async {
      final updater = ServerUpdater(
        client: MockClient((request) async {
          expect(request.url.path, '/healthz');
          return _json({
            'ok': true,
            'version': '2.9.0',
            'self_update': true,
            'self_update_enabled': true,
            'authentication': true,
          });
        }),
      );
      final health = await updater.fetchHealth('http://192.168.0.10:8888');
      expect(health.version, '2.9.0');
      expect(health.selfUpdate, isTrue);
      expect(health.selfUpdateEnabled, isTrue);
      expect(health.authentication, isTrue);
    });

    test('bundle TTS incompatível aparece no healthz e no update', () async {
      final auxiliaries = {
        'server_tts': {'present': true, 'api': 99, 'compatible': false},
        'tts_manager': {'present': true, 'api': 1, 'compatible': true},
      };
      final updater = ServerUpdater(
        client: MockClient((request) async {
          if (request.url.path == '/healthz') {
            return _json({
              'ok': true,
              'version': '3.0.0',
              'self_update': true,
              'auxiliaries': auxiliaries,
            });
          }
          return _json({
            'ok': true,
            'to': '3.1.0',
            'auxiliaries': auxiliaries,
            'warning':
                'auxiliary bundle incompatible with this server: '
                'server_tts; update the TTS bundle manually',
          }, 202);
        }),
      );
      final health = await updater.fetchHealth('http://host:8888');
      expect(health.incompatibleAuxiliaries, ['server_tts']);
      final incompatible = await updater.requestUpdate(
        'http://host:8888',
        token: 't',
        version: '3.1.0',
      );
      expect(incompatible, ['server_tts']);
    });

    test('aceitação compatível não é o mesmo que aceitação muda', () async {
      // The section falls back to the pre-update health warning
      // only when the acceptance said nothing about the bundles.
      // An acceptance reporting them compatible must clear it, so
      // the two answers have to be distinguishable here.
      final compatible = ServerUpdater(
        client: MockClient(
          (_) async => _json({
            'ok': true,
            'to': '3.1.0',
            'auxiliaries': {
              'server_tts': {'present': true, 'api': 1, 'compatible': true},
              'tts_manager': {
                'present': false,
                'api': null,
                'compatible': false,
              },
            },
          }, 202),
        ),
      );
      expect(
        await compatible.requestUpdate(
          'http://host:8888',
          token: 'segredo',
          version: '3.1.0',
        ),
        isEmpty,
      );

      final silent = ServerUpdater(
        client: MockClient(
          (_) async => _json({'ok': true, 'to': '3.1.0'}, 202),
        ),
      );
      expect(
        await silent.requestUpdate(
          'http://host:8888',
          token: 'segredo',
          version: '3.1.0',
        ),
        isNull,
      );
    });

    test('servidor antigo não anuncia o atualizador', () async {
      final updater = ServerUpdater(
        client: MockClient(
          (_) async => _json({'ok': true, 'version': '2.8.0'}),
        ),
      );
      final health = await updater.fetchHealth('http://host:8888');
      expect(health.selfUpdate, isFalse);
    });

    test('healthz com tipos inesperados degrada, não trava', () async {
      for (final body in [
        {'ok': true, 'version': 291, 'self_update': 'sim', 'authentication': 1},
        {
          'ok': true,
          'version': ['2', '9'],
          'self_update_enabled': 'yes',
        },
        {'ok': true},
      ]) {
        final updater = ServerUpdater(
          client: MockClient((_) async => _json(body)),
        );
        final health = await updater.fetchHealth('http://host:8888');
        expect(health.version, '?');
        expect(health.selfUpdate, isFalse);
        expect(health.selfUpdateEnabled, isFalse);
        expect(health.authentication, isFalse);
      }
    });

    test('pedido manda só a versão, com o token no header', () async {
      late http.Request seen;
      final updater = ServerUpdater(
        client: MockClient((request) async {
          seen = request;
          return _json({'ok': true, 'to': '2.10.0'}, 202);
        }),
      );
      await updater.requestUpdate(
        'http://host:8888',
        token: 'segredo',
        version: '2.10.0',
      );
      expect(seen.url.path, '/api/server-update');
      expect(seen.headers['Authorization'], 'Bearer segredo');
      expect(jsonDecode(seen.body), {'version': '2.10.0'});
    });

    test('401/403 viram unauthorized e 404 vira servidor antigo', () async {
      for (final (status, kind) in [
        (401, ServerUpdateErrorKind.unauthorized),
        (403, ServerUpdateErrorKind.unauthorized),
        (404, ServerUpdateErrorKind.oldServer),
        (502, ServerUpdateErrorKind.rejected),
      ]) {
        final updater = ServerUpdater(
          client: MockClient(
            (_) async => _json({'error': 'checksum mismatch'}, status),
          ),
        );
        await expectLater(
          updater.requestUpdate('http://host', token: 't', version: '2.10.0'),
          throwsA(
            isA<ServerUpdateException>()
                .having((e) => e.kind, 'kind', kind)
                .having((e) => e.message, 'message', 'checksum mismatch'),
          ),
        );
      }
    });

    test(
      '502/504 de proxy sem erro do servidor espera a versão nova',
      () async {
        // O download síncrono estourou o timeout do proxy, mas o
        // servidor seguiu atualizando: não é falha, é espera. O 502
        // com corpo de erro do próprio servidor continua rejeitado
        // (teste acima).
        for (final status in [502, 504]) {
          var healthCalls = 0;
          final updater = ServerUpdater(
            client: MockClient((request) async {
              if (request.url.path == '/api/server-update') {
                return http.Response('<html>Bad Gateway</html>', status);
              }
              healthCalls++;
              return _json({
                'ok': true,
                'version': healthCalls < 2 ? '2.9.0' : '2.10.0',
                'self_update': true,
              });
            }),
          );
          await updater.requestUpdate(
            'http://host',
            token: 't',
            version: '2.10.0',
            ambiguousWaitTimeout: const Duration(seconds: 5),
            waitInterval: Duration.zero,
          );
          // Old version, then two consecutive new-version answers.
          expect(healthCalls, 3);
        }
      },
    );

    test('timeout do POST espera a versão nova em vez de falhar', () async {
      final updater = ServerUpdater(
        client: MockClient((request) async {
          if (request.url.path == '/api/server-update') {
            // O servidor ainda está baixando; a resposta não vem.
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return _json({'ok': true}, 202);
          }
          return _json({'ok': true, 'version': '2.10.0', 'self_update': true});
        }),
      );
      await updater.requestUpdate(
        'http://host',
        token: 't',
        version: '2.10.0',
        requestTimeout: const Duration(milliseconds: 20),
        ambiguousWaitTimeout: const Duration(seconds: 5),
        waitInterval: Duration.zero,
      );
    });

    test('ambíguo sem versão nova vira timeout honesto', () async {
      final updater = ServerUpdater(
        client: MockClient((request) async {
          if (request.url.path == '/api/server-update') {
            return http.Response('<html>Gateway Timeout</html>', 504);
          }
          return _json({'ok': true, 'version': '2.9.0'});
        }),
      );
      await expectLater(
        updater.requestUpdate(
          'http://host',
          token: 't',
          version: '2.10.0',
          ambiguousWaitTimeout: const Duration(milliseconds: 50),
          waitInterval: const Duration(milliseconds: 10),
        ),
        throwsA(
          isA<ServerUpdateException>().having(
            (e) => e.kind,
            'kind',
            ServerUpdateErrorKind.timeout,
          ),
        ),
      );
    });

    test('espera a versão nova responder depois do reinício', () async {
      var calls = 0;
      final updater = ServerUpdater(
        client: MockClient((_) async {
          calls++;
          if (calls < 3) throw http.ClientException('connection refused');
          return _json({'ok': true, 'version': '2.10.0', 'self_update': true});
        }),
      );
      await updater.waitForVersion(
        'http://host',
        '2.10.0',
        timeout: const Duration(seconds: 5),
        interval: Duration.zero,
      );
      // Two consecutive healthz answers as the new version confirm.
      expect(calls, 4);
    });

    test('um healthz só não confirma: flap zera a contagem', () async {
      var calls = 0;
      final updater = ServerUpdater(
        client: MockClient((_) async {
          calls++;
          // New version answers once, dies, then answers for good:
          // confirmation needs the last two in a row.
          if (calls == 2) throw http.ClientException('connection refused');
          return _json({'ok': true, 'version': '2.10.0', 'self_update': true});
        }),
      );
      await updater.waitForVersion(
        'http://host',
        '2.10.0',
        timeout: const Duration(seconds: 5),
        interval: Duration.zero,
      );
      expect(calls, 4);
    });

    test('timeout é honesto quando a versão nova não responde', () async {
      final updater = ServerUpdater(
        client: MockClient(
          (_) async => _json({'ok': true, 'version': '2.9.0'}),
        ),
      );
      await expectLater(
        updater.waitForVersion(
          'http://host',
          '2.10.0',
          timeout: const Duration(milliseconds: 50),
          interval: const Duration(milliseconds: 10),
        ),
        throwsA(
          isA<ServerUpdateException>().having(
            (e) => e.kind,
            'kind',
            ServerUpdateErrorKind.timeout,
          ),
        ),
      );
    });
  });

  group('ServerUpdateSection', () {
    setUp(ServerUpdateSection.resetLatestVersionCacheForTest);

    Widget wrap(
      ServerUpdater updater, {
      String token = 'segredo',
      String serverUrl = 'http://host:8888',
      bool enabled = true,
      Future<String> Function()? latestVersionLoader,
      Duration checkDebounce = const Duration(milliseconds: 600),
    }) => MaterialApp(
      locale: const Locale('pt', 'BR'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ServerUpdateSection(
          serverUrl: serverUrl,
          token: token,
          updates: UpdateChecker(),
          enabled: enabled,
          updater: updater,
          latestVersionLoader: latestVersionLoader ?? () async => '2.10.0',
          checkDebounce: checkDebounce,
        ),
      ),
    );

    ServerUpdater fakeHealth(Map<String, Object?> health) =>
        ServerUpdater(client: MockClient((_) async => _json(health)));

    testWidgets('servidor antigo pede uma última atualização manual', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(fakeHealth({'ok': true, 'version': '2.8.0'})),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('última atualização manual'), findsOneWidget);
      expect(find.text('Atualizar servidor'), findsNothing);
    });

    testWidgets('versão nova disponível mostra o botão', (tester) async {
      await tester.pumpWidget(
        wrap(
          fakeHealth({
            'ok': true,
            'version': '2.9.0',
            'self_update': true,
            'authentication': true,
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('2.10.0 está disponível'), findsOneWidget);
      expect(find.text('Atualizar servidor'), findsOneWidget);
    });

    testWidgets('sem token o botão fica bloqueado com explicação', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          fakeHealth({
            'ok': true,
            'version': '2.9.0',
            'self_update': true,
            'authentication': true,
          }),
          token: '',
        ),
      );
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Atualizar servidor'),
      );
      expect(button.onPressed, isNull);
      expect(find.textContaining('SEPIA_TOKEN'), findsOneWidget);
    });

    testWidgets(
      'servidor sem token configurado bloqueia o botão mesmo com token no app',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            fakeHealth({
              'ok': true,
              'version': '2.9.0',
              'self_update': true,
              'self_update_enabled': false,
              'authentication': false,
            }),
          ),
        );
        await tester.pumpAndSettle();
        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Atualizar servidor'),
        );
        expect(button.onPressed, isNull);
        expect(find.textContaining('SEPIA_TOKEN'), findsOneWidget);
      },
    );

    testWidgets('servidor atual diz que está na mais recente', (tester) async {
      await tester.pumpWidget(
        wrap(
          fakeHealth({
            'ok': true,
            'version': '2.10.0',
            'self_update': true,
            'authentication': false,
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('a mais recente'), findsOneWidget);
      expect(find.text('Atualizar servidor'), findsNothing);
    });

    testWidgets('sincronização desligada não consulta nada', (tester) async {
      var healthCalls = 0;
      var latestCalls = 0;
      final updater = ServerUpdater(
        client: MockClient((_) async {
          healthCalls++;
          return _json({'ok': true, 'version': '2.9.0', 'self_update': true});
        }),
      );
      Future<String> loader() async {
        latestCalls++;
        return '2.10.0';
      }

      await tester.pumpWidget(
        wrap(updater, enabled: false, latestVersionLoader: loader),
      );
      await tester.pumpAndSettle();
      expect(healthCalls, 0);
      expect(latestCalls, 0);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // Turning sync on is what starts checking.
      await tester.pumpWidget(
        wrap(updater, enabled: true, latestVersionLoader: loader),
      );
      await tester.pumpAndSettle();
      expect(healthCalls, 1);
      expect(latestCalls, 1);
    });

    testWidgets('digitar o endereço só consulta depois da pausa', (
      tester,
    ) async {
      var healthCalls = 0;
      final updater = ServerUpdater(
        client: MockClient((_) async {
          healthCalls++;
          return _json({'ok': true, 'version': '2.9.0', 'self_update': true});
        }),
      );
      const debounce = Duration(milliseconds: 100);
      await tester.pumpWidget(wrap(updater, checkDebounce: debounce));
      await tester.pumpAndSettle();
      expect(healthCalls, 1);
      // One rebuild per keystroke, as the settings field produces.
      for (final url in ['http://h', 'http://ho', 'http://host:8889']) {
        await tester.pumpWidget(
          wrap(updater, serverUrl: url, checkDebounce: debounce),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(healthCalls, 1);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(healthCalls, 2);
    });

    testWidgets('editar o token não reconsulta servidor nem GitHub', (
      tester,
    ) async {
      var healthCalls = 0;
      var latestCalls = 0;
      final updater = ServerUpdater(
        client: MockClient((_) async {
          healthCalls++;
          return _json({
            'ok': true,
            'version': '2.9.0',
            'self_update': true,
            'authentication': true,
          });
        }),
      );
      Future<String> loader() async {
        latestCalls++;
        return '2.10.0';
      }

      await tester.pumpWidget(
        wrap(updater, token: '', latestVersionLoader: loader),
      );
      await tester.pumpAndSettle();
      expect(healthCalls, 1);
      expect(latestCalls, 1);
      for (final token in ['s', 'se', 'segredo']) {
        await tester.pumpWidget(
          wrap(updater, token: token, latestVersionLoader: loader),
        );
        await tester.pumpAndSettle();
      }
      expect(healthCalls, 1);
      expect(latestCalls, 1);
      // The button still unlocks once a token exists.
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Atualizar servidor'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('versão mais nova vem do cache na segunda visita', (
      tester,
    ) async {
      var latestCalls = 0;
      Future<String> loader() async {
        latestCalls++;
        return '2.10.0';
      }

      final updater = fakeHealth({
        'ok': true,
        'version': '2.9.0',
        'self_update': true,
        'authentication': true,
      });
      await tester.pumpWidget(wrap(updater, latestVersionLoader: loader));
      await tester.pumpAndSettle();
      expect(latestCalls, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(wrap(updater, latestVersionLoader: loader));
      await tester.pumpAndSettle();
      expect(latestCalls, 1);
      expect(find.textContaining('2.10.0 está disponível'), findsOneWidget);
    });

    testWidgets('healthz malformado não deixa o spinner girando', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(fakeHealth({'ok': true, 'version': 291, 'self_update': 'sim'})),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('última atualização manual'), findsOneWidget);
    });
  });
}
