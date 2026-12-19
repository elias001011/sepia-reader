import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/services/ai/local_summary_engine_io.dart';

/// The generation queue is what stands between "summary + chat at the
/// same time" and two 1 GB models resident at once.
void main() {
  test('jobs rodam um de cada vez, na ordem', () async {
    final queue = LocalModelGenerationQueue();
    final gate = Completer<void>();
    final order = <String>[];
    final first = queue.run(() async {
      order.add('first-start');
      await gate.future;
      order.add('first-end');
      return 1;
    });
    final second = queue.run(() async {
      order.add('second');
      return 2;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(order, ['first-start']);
    gate.complete();
    expect(await first, 1);
    expect(await second, 2);
    expect(order, ['first-start', 'first-end', 'second']);
  });

  test('cancelar na fila não roda o job nem espera a vez', () async {
    final queue = LocalModelGenerationQueue();
    final gate = Completer<void>();
    var secondRan = false;
    final first = queue.run(() async {
      await gate.future;
      return 1;
    });
    final token = SummaryCancelToken();
    final second = queue.run(() async {
      secondRan = true;
      return 2;
    }, cancelToken: token);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    token.cancel();
    // Completes as cancelled while the first job is still running:
    // no model load, no waiting for the queue to drain.
    await expectLater(
      second.timeout(const Duration(seconds: 2)),
      throwsA(
        isA<SummaryException>().having(
          (e) => e.failure,
          'failure',
          SummaryFailure.cancelled,
        ),
      ),
    );
    expect(secondRan, isFalse);
    gate.complete();
    expect(await first, 1);
    // The queue still serves the next job after a dropped one.
    expect(await queue.run(() async => 3), 3);
    expect(secondRan, isFalse);
  });

  test('job já cancelado nem entra na fila', () async {
    final queue = LocalModelGenerationQueue();
    final token = SummaryCancelToken()..cancel();
    var ran = false;
    await expectLater(
      queue.run(() async {
        ran = true;
        return 1;
      }, cancelToken: token),
      throwsA(isA<SummaryException>()),
    );
    expect(ran, isFalse);
  });

  test('erro de um job não trava os próximos', () async {
    final queue = LocalModelGenerationQueue();
    await expectLater(
      queue.run<int>(() async => throw StateError('boom')),
      throwsStateError,
    );
    expect(await queue.run(() async => 42), 42);
  });

  test('watchdog envenena a fila sem liberar o slot', () async {
    final queue = LocalModelGenerationQueue(
      jobTimeout: const Duration(milliseconds: 80),
    );
    final gate = Completer<void>();
    var secondRan = false;
    final stuck = queue.run(() async {
      await gate.future;
      return 1;
    });
    final waiting = queue.run(() async {
      secondRan = true;
      return 2;
    });
    bool isStuck(Object e) =>
        e is SummaryException && e.failure == SummaryFailure.localStuck;
    // Both the wedged job and the one behind it fail with the clear
    // error instead of hanging until the app is killed.
    await expectLater(stuck, throwsA(predicate(isStuck)));
    await expectLater(waiting, throwsA(predicate(isStuck)));
    expect(queue.isPoisoned, isTrue);
    expect(secondRan, isFalse);
    // New local jobs are refused until restart — even after the
    // wedged job finally unwinds and frees its slot.
    await expectLater(queue.run(() async => 3), throwsA(predicate(isStuck)));
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await expectLater(queue.run(() async => 3), throwsA(predicate(isStuck)));
    expect(secondRan, isFalse);
  });

  test('heartbeat por parte: job longo legítimo não envenena', () async {
    // A multi-part summary can run far past the watchdog window as
    // long as parts keep finishing; only a part that never returns
    // is stuck.
    final queue = LocalModelGenerationQueue(
      jobTimeout: const Duration(milliseconds: 80),
    );
    final result = await queue.run(() async {
      for (var part = 0; part < 6; part++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        queue.heartbeat();
      }
      return 7;
    });
    expect(result, 7);
    expect(queue.isPoisoned, isFalse);
    expect(await queue.run(() async => 8), 8);
  });

  test('job que termina antes do watchdog não envenena', () async {
    final queue = LocalModelGenerationQueue(
      jobTimeout: const Duration(milliseconds: 200),
    );
    expect(await queue.run(() async => 1), 1);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(queue.isPoisoned, isFalse);
    expect(await queue.run(() async => 2), 2);
  });
}
