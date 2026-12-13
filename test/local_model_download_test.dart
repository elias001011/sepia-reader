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
  File modelFile() => File('${dir.path}/ai-models/fake-model.gguf');

  Future<void> seedPart(int bytes) async {
    await partFile().parent.create(recursive: true);
    await partFile().writeAsBytes(List.filled(bytes, 7));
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
          List.filled(1000, 3),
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
          Stream.value(List.filled(950, 5)),
          200,
          contentLength: 1000,
        ),
      ),
    );
    await expectLater(engine.download(model), throwsA(isA<SummaryException>()));
    expect(await modelFile().exists(), isFalse);
    // Partial kept for resume.
    expect(await partFile().length(), 950);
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
}

class _FixedLengthClient extends http.BaseClient {
  _FixedLengthClient(this.response);
  final http.StreamedResponse response;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      response;
}
