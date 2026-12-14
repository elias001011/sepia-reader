import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/local_model_catalog.dart';
import 'package:sepia_reader/services/ai/local_summary_engine_io.dart';

const model = LocalSummaryModel(
  id: 'fake-model',
  label: 'Fake',
  repo: 'fake/repo',
  file: 'fake.gguf',
  approxBytes: 1000,
  license: 'test',
  chunkChars: 10000,
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sepia-download-test');
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  File partFile() => File('${dir.path}/ai-models/fake-model.gguf.part');
  File validatorFile() => File('${partFile().path}.validator');
  File modelFile() => File('${dir.path}/ai-models/fake-model.gguf');

  /// A plausible GGUF prefix: the installer checks the magic bytes.
  List<int> ggufBytes(int bytes, [int fill = 7]) => [
    0x47, 0x47, 0x55, 0x46, // GGUF
    ...List.filled(bytes - 4, fill),
  ];

  Future<void> seedPart(int bytes, {String? etag}) async {
    await partFile().parent.create(recursive: true);
    await partFile().writeAsBytes(ggufBytes(bytes));
    if (etag != null) {
      await validatorFile().writeAsString('etag:$etag');
    }
  }

  test('416 com .part completo instala em vez de repetir o erro', () async {
    await seedPart(1000);
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient((request) async {
        expect(request.headers['Range'], 'bytes=1000-');
        return http.Response(
          '',
          416,
          headers: {'content-range': 'bytes */1000'},
        );
      }),
    );
    await engine.download(model);
    expect(await modelFile().exists(), isTrue);
    expect(await modelFile().length(), 1000);
    expect(await partFile().exists(), isFalse);
  });

  test('416 com .part maior que o total recomeça do zero', () async {
    await seedPart(1050);
    final ranges = <String?>[];
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient((request) async {
        ranges.add(request.headers['Range']);
        if (request.headers['Range'] != null) {
          return http.Response(
            '',
            416,
            headers: {'content-range': 'bytes */1000'},
          );
        }
        return http.Response.bytes(
          ggufBytes(1000, 3),
          200,
          headers: {'content-length': '1000'},
        );
      }),
    );
    await engine.download(model);
    expect(ranges, ['bytes=1050-', null]);
    expect(await modelFile().length(), 1000);
  });

  test('stream truncado contra o Content-Length não instala', () async {
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      // 950 bytes delivered of a stated 1000: above the old
      // 90%-of-approx check, still not the whole file. A raw
      // StreamedResponse because Response.bytes would recompute the
      // content length from the body it was given.
      clientFactory: () => _FixedLengthClient(
        http.StreamedResponse(
          Stream.value(ggufBytes(950, 5)),
          200,
          contentLength: 1000,
          headers: {'etag': '"v1"'},
        ),
      ),
    );
    await expectLater(engine.download(model), throwsA(isA<SummaryException>()));
    expect(await modelFile().exists(), isFalse);
    // Partial kept for resume, with the validator that proves
    // which server file it is a prefix of.
    expect(await partFile().length(), 950);
    expect(await validatorFile().readAsString(), contains('"v1"'));
  });

  test('retomada confere o total do Content-Range', () async {
    await seedPart(600);
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient((request) async {
        expect(request.headers['Range'], 'bytes=600-');
        return http.Response.bytes(
          List.filled(400, 9),
          206,
          headers: {
            'content-length': '400',
            'content-range': 'bytes 600-999/1000',
          },
        );
      }),
    );
    await engine.download(model);
    expect(await modelFile().length(), 1000);
  });

  test(
    'retomada manda If-Range e 200 (arquivo mudou) recomeça do zero',
    () async {
      await seedPart(600, etag: '"v1"');
      final engine = createLocalSummaryEngineForTest(
        supportDirectoryPath: () async => dir.path,
        clientFactory: () => MockClient((request) async {
          expect(request.headers['Range'], 'bytes=600-');
          expect(request.headers['If-Range'], '"v1"');
          // The file changed: the server answers the whole new file
          // instead of the tail of the old one.
          return http.Response.bytes(
            ggufBytes(1000, 3),
            200,
            headers: {'content-length': '1000', 'etag': '"v2"'},
          );
        }),
      );
      await engine.download(model);
      final installed = await modelFile().readAsBytes();
      expect(installed.length, 1000);
      // New file throughout, not old prefix spliced with new tail.
      expect(installed[10], 3);
      expect(await validatorFile().exists(), isFalse);
    },
  );

  test('206 com ETag diferente do parcial não emenda: recomeça', () async {
    await seedPart(600, etag: '"v1"');
    final ranges = <String?>[];
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient((request) async {
        ranges.add(request.headers['Range']);
        if (request.headers['Range'] != null) {
          // A server ignoring If-Range, serving a changed file.
          return http.Response.bytes(
            List.filled(400, 9),
            206,
            headers: {
              'content-length': '400',
              'content-range': 'bytes 600-999/1000',
              'etag': '"v2"',
            },
          );
        }
        return http.Response.bytes(
          ggufBytes(1000, 3),
          200,
          headers: {'content-length': '1000', 'etag': '"v2"'},
        );
      }),
    );
    await engine.download(model);
    expect(ranges, ['bytes=600-', null]);
    expect((await modelFile().readAsBytes())[10], 3);
  });

  test('206 começando em outro offset não emenda: recomeça', () async {
    await seedPart(600);
    final ranges = <String?>[];
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient((request) async {
        ranges.add(request.headers['Range']);
        if (request.headers['Range'] != null) {
          return http.Response.bytes(
            ggufBytes(1000, 9),
            206,
            headers: {
              'content-length': '1000',
              'content-range': 'bytes 0-999/1000',
            },
          );
        }
        return http.Response.bytes(
          ggufBytes(1000, 3),
          200,
          headers: {'content-length': '1000'},
        );
      }),
    );
    await engine.download(model);
    expect(ranges, ['bytes=600-', null]);
    expect(await modelFile().length(), 1000);
  });

  test('200 que não é GGUF não instala nem fica pra retomada', () async {
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient(
        (_) async => http.Response.bytes(
          List.filled(1000, 60), // an HTML error page, say
          200,
          headers: {'content-length': '1000'},
        ),
      ),
    );
    await expectLater(engine.download(model), throwsA(isA<SummaryException>()));
    expect(await modelFile().exists(), isFalse);
    expect(await partFile().exists(), isFalse);
  });

  test('conexão travada estoura o timeout de inatividade', () async {
    final stalled = StreamController<List<int>>();
    addTearDown(stalled.close);
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      downloadInactivityTimeout: const Duration(milliseconds: 150),
      clientFactory: () => _FixedLengthClient(
        http.StreamedResponse(stalled.stream, 200, contentLength: 1000),
      ),
    );
    final watch = Stopwatch()..start();
    await expectLater(
      engine.download(model),
      throwsA(
        isA<SummaryException>().having(
          (e) => e.failure,
          'failure',
          SummaryFailure.network,
        ),
      ),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(await modelFile().exists(), isFalse);
  });

  test('cancelar funciona mesmo com a conexão travada', () async {
    final stalled = StreamController<List<int>>();
    addTearDown(stalled.close);
    final token = SummaryCancelToken();
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      // Long inactivity timeout: only the cancel can end this.
      downloadInactivityTimeout: const Duration(minutes: 5),
      clientFactory: () => _FixedLengthClient(
        http.StreamedResponse(stalled.stream, 200, contentLength: 1000),
      ),
    );
    final download = engine.download(model, cancelToken: token);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    token.cancel();
    await expectLater(
      download.timeout(const Duration(seconds: 5)),
      throwsA(
        isA<SummaryException>().having(
          (e) => e.failure,
          'failure',
          SummaryFailure.cancelled,
        ),
      ),
    );
    expect(await modelFile().exists(), isFalse);
  });

  test('cancelamento no último byte impede o rename final', () async {
    final token = SummaryCancelToken();
    final engine = createLocalSummaryEngineForTest(
      supportDirectoryPath: () async => dir.path,
      clientFactory: () => MockClient(
        (_) async => http.Response.bytes(
          ggufBytes(1000),
          200,
          headers: {'content-length': '1000'},
        ),
      ),
    );
    await expectLater(
      engine.download(
        model,
        cancelToken: token,
        onProgress: (received, total) {
          if (received == total) token.cancel();
        },
      ),
      throwsA(
        isA<SummaryException>().having(
          (e) => e.failure,
          'failure',
          SummaryFailure.cancelled,
        ),
      ),
    );
    expect(await modelFile().exists(), isFalse);
    // The complete partial stays, so the next attempt resumes at 416.
    expect(await partFile().length(), 1000);
  });
}

class _FixedLengthClient extends http.BaseClient {
  _FixedLengthClient(this.response);
  final http.StreamedResponse response;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      response;
}
