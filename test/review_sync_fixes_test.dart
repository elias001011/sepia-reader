import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/models/document_ai_chat.dart';
import 'package:sepia_reader/models/document_summary.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/services/storage_service.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

final _now = DateTime.utc(2026, 12, 20);

LibraryDocument _doc(String id) => LibraryDocument(
  id: id,
  title: 'Doc $id',
  content: 'Texto $id',
  extension: 'md',
  createdAt: _now,
  updatedAt: _now,
);

DocumentSummary _summary(String documentId) => DocumentSummary(
  documentId: documentId,
  text: 'Resumo de $documentId',
  locale: 'pt-BR',
  provider: 'gemini',
  model: 'm',
  sourceHash: 'h',
  createdAt: _now,
  updatedAt: _now,
);

DocumentAiChat _chat(String documentId) => DocumentAiChat(
  documentId: documentId,
  messages: const [],
  contextAttachments: const [],
  createdAt: _now,
  updatedAt: _now,
);

void _enableSync() {
  SharedPreferences.setMockInitialValues({
    'sepia.syncconfig.v1': jsonEncode(
      const SyncConfig(enabled: true, serverUrl: 'https://sync.test').toJson(),
    ),
  });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('documents falhando não tombstona resumo/chat órfão aparente', () async {
    _enableSync();
    final puts = <String, List<dynamic>>{};
    var documentsHealthy = false;
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          puts[request.url.path] = jsonDecode(request.body) as List<dynamic>;
          return http.Response.bytes(utf8.encode(request.body), 200);
        }
        return switch (request.url.path) {
          '/api/documents' =>
            documentsHealthy
                ? http.Response(jsonEncode([_doc('a').toJson()]), 200)
                : http.Response('[]', 503),
          '/api/summaries' => http.Response(
            jsonEncode([_summary('a').toJson(), _summary('orfao').toJson()]),
            200,
          ),
          '/api/ai-chats' => http.Response(
            jsonEncode([_chat('orfao').toJson()]),
            200,
          ),
          '/api/settings' => http.Response('{}', 200),
          _ => http.Response('[]', 200),
        };
      }),
    );
    final controller = AppController(
      storage: storage,
      updateChecker: offlineUpdateChecker(),
    );
    await controller.initialize();

    // /api/documents down, summaries/ai-chats answering: the pulled
    // records belong to documents this device has not seen yet, so
    // nothing may be tombstoned — let alone pushed as a deletion.
    expect(await controller.forceSync(), SyncRunResult.partial);
    expect(controller.summaryForDocument('a'), isNotNull);
    expect(controller.summaryForDocument('orfao'), isNotNull);
    expect(controller.aiChatForDocument('orfao'), isNotNull);
    await storage.waitForPendingSync();
    for (final body in puts.values) {
      for (final record in body) {
        expect((record as Map)['deletedAt'], isNull);
      }
    }

    // Documents syncing again: now 'orfao' really has no document,
    // and the orphan cleanup runs as before.
    documentsHealthy = true;
    puts.clear();
    await controller.forceSync();
    await storage.waitForPendingSync();
    expect(controller.summaryForDocument('a'), isNotNull);
    expect(controller.summaryForDocument('orfao'), isNull);
    expect(controller.aiChatForDocument('orfao'), isNull);
    final pushedSummaries = puts['/api/summaries']!;
    final orphan = pushedSummaries.cast<Map<String, dynamic>>().singleWhere(
      (record) => record['documentId'] == 'orfao',
    );
    expect(orphan['deletedAt'], isNotNull);
    controller.dispose();
  });

  test('save de resumos com snapshot velho não apaga o do disco', () async {
    _enableSync();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'sepia.summaries.v1',
      jsonEncode([_summary('do-servidor').toJson()]),
    );
    List<dynamic>? pushed;
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          pushed = jsonDecode(request.body) as List<dynamic>;
        }
        return http.Response('[]', 200);
      }),
    );
    // A generation finishing during a sync saves the controller list
    // as it was before the merge: it does not hold 'do-servidor'.
    await storage.saveSummaries([_summary('recem-gerado')]);
    final disk = jsonDecode(prefs.getString('sepia.summaries.v1')!) as List;
    expect(
      disk.map((record) => (record as Map)['documentId']),
      containsAll(['do-servidor', 'recem-gerado']),
    );
    await storage.waitForPendingSync();
    expect(
      pushed!.map((record) => (record as Map)['documentId']),
      containsAll(['do-servidor', 'recem-gerado']),
    );
  });

  test('push coalescido relê o disco ao flushar', () async {
    _enableSync();
    final prefs = await SharedPreferences.getInstance();
    List<dynamic>? pushed;
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          pushed = jsonDecode(request.body) as List<dynamic>;
        }
        return http.Response('[]', 200);
      }),
    );
    await storage.saveSummaries([_summary('a')]);
    // While the coalesced snapshot waited, a reconcile merged a
    // second summary into disk (and pushed it). The flush must not
    // overwrite that on a replace-only server with the older body.
    await prefs.setString(
      'sepia.summaries.v1',
      jsonEncode([_summary('a').toJson(), _summary('b').toJson()]),
    );
    await storage.waitForPendingSync();
    expect(
      pushed!.map((record) => (record as Map)['documentId']),
      containsAll(['a', 'b']),
    );
  });

  test('delta vazio retenta push que não chegou', () async {
    _enableSync();
    final putBodies = <List<dynamic>>[];
    var failPuts = true;
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.url.path == '/healthz') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'write_modes': ['replace', 'merge'],
            }),
            200,
          );
        }
        if (request.method == 'PUT') {
          putBodies.add(jsonDecode(request.body) as List<dynamic>);
          return http.Response('[]', failPuts ? 500 : 200);
        }
        return http.Response('[]', 200);
      }),
    );
    final chat = _chat('a');
    await storage.saveAiChats([chat], changed: [chat]);
    await storage.waitForPendingSync();
    expect(putBodies, hasLength(1));

    // Nothing new changed, but the earlier push never landed: the
    // empty delta must retry instead of assuming convergence.
    failPuts = false;
    await storage.saveAiChats([chat], changed: const []);
    await storage.waitForPendingSync();
    expect(putBodies, hasLength(2));
    expect(putBodies.last.single['documentId'], 'a');

    // Converged now: another empty delta stays silent.
    await storage.saveAiChats([chat], changed: const []);
    await storage.waitForPendingSync();
    expect(putBodies, hasLength(2));
  });

  test('delta depois de falha manda a coleção inteira', () async {
    _enableSync();
    final putBodies = <List<dynamic>>[];
    var failPuts = true;
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.url.path == '/healthz') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'write_modes': ['replace', 'merge'],
            }),
            200,
          );
        }
        if (request.method == 'PUT') {
          putBodies.add(jsonDecode(request.body) as List<dynamic>);
          return http.Response('[]', failPuts ? 500 : 200);
        }
        return http.Response('[]', 200);
      }),
    );
    final first = _chat('a');
    final second = _chat('b');
    await storage.saveAiChats([first], changed: [first]);
    await storage.waitForPendingSync();
    failPuts = false;
    // Only 'b' changed, but 'a' never reached the server: a delta
    // with just 'b' would leave the server missing 'a' forever.
    await storage.saveAiChats([first, second], changed: [second]);
    await storage.waitForPendingSync();
    expect(
      putBodies.last.map((record) => (record as Map)['documentId']),
      containsAll(['a', 'b']),
    );
  });

  test('flush coalescido espera a write queue da coleção', () async {
    _enableSync();
    final putBodies = <List<dynamic>>[];
    final putGate = Completer<void>();
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          putBodies.add(jsonDecode(request.body) as List<dynamic>);
          if (putBodies.length == 1) await putGate.future;
          return http.Response('[]', 200);
        }
        if (request.url.path == '/api/summaries') {
          return http.Response(
            jsonEncode([_summary('do-servidor').toJson()]),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    // A coalesced snapshot waiting out its window...
    await storage.saveSummaries([_summary('a')]);
    // ...a reconcile that merged 'do-servidor' into disk and is
    // holding the write queue while its push is in flight...
    final reconciling = storage.loadSummaries();
    for (var i = 0; i < 300 && putBodies.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(putBodies, hasLength(1));
    // ...and a save queued behind that reconcile, carrying 'c'.
    final saving = storage.saveSummaries([_summary('a'), _summary('c')]);
    // Flushing now must refresh inside the write queue, behind
    // both: refreshing outside it read the disk before 'c' landed
    // and enqueued a body without 'c' behind the reconcile's push,
    // overwriting it on a replace-only server.
    final flushing = storage.waitForPendingSync();
    putGate.complete();
    await Future.wait([reconciling, saving, flushing]);
    await storage.waitForPendingSync();
    List<Object?> idsOf(List<dynamic> body) =>
        body.map((record) => (record as Map)['documentId']).toList();
    expect(idsOf(putBodies[1]), containsAll(['a', 'c', 'do-servidor']));
    expect(idsOf(putBodies.last), containsAll(['a', 'c', 'do-servidor']));
  });

  test('delta vazio confere a falha ao rodar, não ao salvar', () async {
    _enableSync();
    final putBodies = <List<dynamic>>[];
    final putGate = Completer<void>();
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.url.path == '/healthz') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'write_modes': ['replace', 'merge'],
            }),
            200,
          );
        }
        if (request.method == 'PUT') {
          putBodies.add(jsonDecode(request.body) as List<dynamic>);
          if (putBodies.length == 1) {
            await putGate.future;
            return http.Response('[]', 500);
          }
          return http.Response('[]', 200);
        }
        return http.Response('[]', 200);
      }),
    );
    final chat = _chat('a');
    await storage.saveAiChats([chat], changed: [chat]);
    for (var i = 0; i < 300 && putBodies.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(putBodies, hasLength(1));
    // The empty delta is saved while the first push is still in
    // flight: at save time the path looks clean, so the retry
    // decision has to happen when the check runs behind that push.
    await storage.saveAiChats([chat], changed: const []);
    putGate.complete();
    await storage.waitForPendingSync();
    expect(putBodies, hasLength(2));
    expect(putBodies.last.single['documentId'], 'a');
  });

  test('save de documentos com snapshot velho não apaga o do disco', () async {
    _enableSync();
    final prefs = await SharedPreferences.getInstance();
    final newer = _doc('a').copyWith(
      content: 'versão do servidor',
      updatedAt: _now.add(const Duration(hours: 1)),
    );
    final deleted = _doc('apagado').copyWith(
      content: '',
      updatedAt: _now.add(const Duration(hours: 1)),
      deletedAt: _now.add(const Duration(hours: 1)),
    );
    await prefs.setString(
      'sepia.documents.v1',
      jsonEncode([
        _doc('do-servidor').toJson(),
        newer.toJson(),
        deleted.toJson(),
      ]),
    );
    List<dynamic>? pushed;
    final storage = StorageService(
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          pushed = jsonDecode(request.body) as List<dynamic>;
        }
        return http.Response('[]', 200);
      }),
    );
    // A snapshot from before the sync: it lacks 'do-servidor',
    // holds an older 'a', and still has 'apagado' alive. Writing
    // it verbatim erased the merged records and resurrected the
    // deleted one; documents merge on save like every collection.
    await storage.saveDocuments([
      _doc('recem-criado'),
      _doc('a'),
      _doc('apagado'),
    ]);
    final disk = jsonDecode(prefs.getString('sepia.documents.v1')!) as List;
    Map<String, dynamic> byId(List<dynamic> records, String id) => records
        .cast<Map<String, dynamic>>()
        .singleWhere((record) => record['id'] == id);
    expect(
      disk.map((record) => (record as Map)['id']),
      containsAll(['do-servidor', 'recem-criado', 'a', 'apagado']),
    );
    expect(byId(disk, 'a')['content'], 'versão do servidor');
    expect(byId(disk, 'apagado')['deletedAt'], isNotNull);
    await storage.waitForPendingSync();
    expect(
      pushed!.map((record) => (record as Map)['id']),
      containsAll(['do-servidor', 'recem-criado', 'a', 'apagado']),
    );
    expect(byId(pushed!, 'apagado')['deletedAt'], isNotNull);
  });
}
