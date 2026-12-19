import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sepia_reader/models/document_ai_chat.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/models/document_summary.dart';
import 'package:sepia_reader/services/ai/document_chat.dart';
import 'package:sepia_reader/services/storage_service.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

DocumentAiChat chat(String documentId, {List<AiChatMessage>? messages}) =>
    DocumentAiChat(
      documentId: documentId,
      messages:
          messages ??
          [
            AiChatMessage(
              id: 'm-$documentId',
              role: AiChatRole.user,
              text: 'pergunta',
              createdAt: DateTime.utc(2026, 8, 27),
            ),
          ],
      contextAttachments: const [],
      createdAt: DateTime.utc(2026, 8, 27),
      updatedAt: DateTime.utc(2026, 8, 27, 1),
    );

DocumentSummary summary(String documentId, String text) => DocumentSummary(
  documentId: documentId,
  text: text,
  locale: 'pt-BR',
  provider: 'gemini',
  model: 'modelo',
  sourceHash: 'hash',
  createdAt: DateTime.utc(2026, 8, 27),
  updatedAt: DateTime.utc(2026, 8, 27, 1),
);

/// Document writes fail, as a full disk would make them.
class _FailingDocumentStorage extends StorageService {
  @override
  Future<void> saveDocument(
    List<LibraryDocument> documents,
    LibraryDocument changed,
  ) => Future.error(StateError('disk full'));

  @override
  Future<void> saveDocuments(
    List<LibraryDocument> documents, {
    List<LibraryDocument>? changed,
  }) => Future.error(StateError('disk full'));
}

void syncOn() {
  SharedPreferences.setMockInitialValues({
    'sepia.syncconfig.v1': jsonEncode({
      'syncEnabled': true,
      'syncServerUrl': 'http://sync.test',
    }),
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('R1 import avulso em lote', () {
    test('importa tudo com uma notificação só', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      var notifications = 0;
      controller.addListener(() => notifications++);

      final imported = await controller.importDocuments([
        (title: 'Um.md', extension: 'md', content: 'a'),
        (title: 'Dois', extension: 'txt', content: 'b'),
        (title: 'Três', extension: 'md', content: 'c'),
      ]);

      expect(imported, 3);
      expect(notifications, 1);
      final titles = controller.documents.map((d) => d.title).toSet();
      // A limpeza de título é a mesma do createDocument avulso.
      expect(titles, containsAll(['Um', 'Dois', 'Três']));
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('sepia.documents.v1')!) as List;
      expect(saved, hasLength(controller.documents.length));
    });

    test('escrita falhando não deixa o lote na biblioteca', () async {
      final controller = AppController(
        storage: _FailingDocumentStorage(),
        updateChecker: offlineUpdateChecker(),
      );
      await controller.initialize();
      final before = controller.documents.length;

      await expectLater(
        controller.importDocuments([
          (title: 'Um', extension: 'md', content: 'a'),
          (title: 'Dois', extension: 'md', content: 'b'),
        ]),
        throwsStateError,
      );
      // Rolled back: nothing unsaved lingers in memory to surface
      // (and persist) on the next save.
      expect(controller.documents, hasLength(before));

      await expectLater(
        controller.createDocument(title: 'Três'),
        throwsStateError,
      );
      expect(controller.documents, hasLength(before));
    });

    test('lote vazio não escreve nem notifica', () async {
      final controller = AppController(updateChecker: offlineUpdateChecker());
      await controller.initialize();
      var notifications = 0;
      controller.addListener(() => notifications++);
      expect(await controller.importDocuments(const []), 0);
      expect(notifications, 0);
    });
  });

  group('contextTitles no corte de histórico', () {
    AiChatMessage contextNote(List<String> titles) => AiChatMessage(
      id: 'note',
      role: AiChatRole.context,
      text: titles.join(', '),
      contextTitles: titles,
      createdAt: DateTime.utc(2026, 8, 27),
    );

    test('nota mais nova com títulos gigantes é cortada, não estoura', () {
      final titles = ['x' * 5000, 'y' * 5000, 'z' * 5000];
      final capped = capAiChatHistory([contextNote(titles)], maxChars: 1000);
      expect(capped, hasLength(1));
      final joined = capped.single.contextTitles.join(', ');
      expect(joined.length, lessThanOrEqualTo(1000));
      expect(joined, isNot(contains('x' * 201)));
    });

    test('muitos títulos: a nota mais nova truncada respeita o teto', () {
      final titles = [for (var i = 0; i < 20; i++) 't$i'.padRight(200, 'x')];
      final capped = capAiChatHistory([contextNote(titles)], maxChars: 1000);
      expect(capped, hasLength(1));
      expect(
        capped.single.contextTitles.join(', ').length,
        lessThanOrEqualTo(1000),
      );
      expect(capped.single.contextTitles.length, lessThan(20));
    });

    test('prompt corta cada título em 200', () {
      final prompt = aiChatPrompt(
        title: 'Doc',
        localeTag: 'pt-BR',
        mainContext: 'corpo',
        mainIsSummary: false,
        attachments: const [],
        history: [
          contextNote(['x' * 5000]),
        ],
        question: 'e aí?',
      );
      expect(prompt, contains('[…cut to fit the context limit…]'));
      expect(prompt, isNot(contains('x' * 201)));
    });
  });

  group('R3 sameAiChatCollections', () {
    test('ordem da coleção não importa, conteúdo importa', () {
      final a = chat('a');
      final b = chat('b');
      expect(sameAiChatCollections([a, b], [b, a]), isTrue);
      final bGained = chat(
        'b',
        messages: [
          ...b.messages,
          AiChatMessage(
            id: 'extra',
            role: AiChatRole.assistant,
            text: 'resposta',
            createdAt: DateTime.utc(2026, 8, 27, 2),
          ),
        ],
      );
      expect(sameAiChatCollections([a, b], [a, bGained]), isFalse);
    });

    test('tombstone ignora mensagens que só existem em memória', () {
      final dead = DocumentAiChat(
        documentId: 'a',
        messages: chat('a').messages,
        contextAttachments: const [],
        createdAt: DateTime.utc(2026, 8, 27),
        updatedAt: DateTime.utc(2026, 8, 27, 1),
        deletedAt: DateTime.utc(2026, 8, 27, 1),
      );
      final deadEmpty = DocumentAiChat(
        documentId: 'a',
        messages: const [],
        contextAttachments: const [],
        createdAt: dead.createdAt,
        updatedAt: dead.updatedAt,
        deletedAt: dead.deletedAt,
      );
      expect(sameAiChatCollections([dead], [deadEmpty]), isTrue);
    });
  });

  group('R3 códigos de erro do teste de conexão', () {
    test('endereço vazio e URL inválida viram código, não texto PT', () async {
      final storage = StorageService(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(
        (await storage.testConnection('')).error,
        SyncTestError.missingAddress,
      );
      expect(
        (await storage.testConnection('ftp://sync.test')).error,
        SyncTestError.invalidUrl,
      );
    });

    test('resposta inesperada e HTTP carregam código e detalhe', () async {
      final unexpected = StorageService(
        client: MockClient(
          (_) async => http.Response(jsonEncode({'ok': false}), 200),
        ),
      );
      expect(
        (await unexpected.testConnection('http://sync.test')).error,
        SyncTestError.unexpectedResponse,
      );
      final failing = StorageService(
        client: MockClient((_) async => http.Response('', 500)),
      );
      final result = await failing.testConnection('http://sync.test');
      expect(result.error, SyncTestError.httpStatus);
      expect(result.errorDetail, 'HTTP 500');
    });
  });

  group('R2 delta de chat', () {
    Future<List<dynamic>> pushedChats({required bool merge}) async {
      syncOn();
      List<dynamic>? pushed;
      final storage = StorageService(
        client: MockClient((request) async {
          if (request.url.path == '/healthz') {
            return http.Response(
              jsonEncode({
                'ok': true,
                if (merge) 'write_modes': ['replace', 'merge'],
              }),
              200,
            );
          }
          if (request.method == 'PUT') {
            pushed = jsonDecode(request.body) as List<dynamic>;
          }
          return http.Response('[]', 200);
        }),
      );
      final a = chat('a');
      final b = chat('b');
      await storage.saveAiChats([a, b], changed: [b]);
      await storage.waitForPendingSync();
      return pushed!;
    }

    test('servidor com merge recebe só o chat alterado', () async {
      final pushed = await pushedChats(merge: true);
      expect(pushed, hasLength(1));
      expect((pushed.single as Map)['id'], 'b');
    });

    test('servidor antigo recebe a coleção inteira', () async {
      final pushed = await pushedChats(merge: false);
      expect(pushed, hasLength(2));
    });

    test('sem changed, a coleção inteira sobe como antes', () async {
      syncOn();
      List<dynamic>? pushed;
      final storage = StorageService(
        client: MockClient((request) async {
          if (request.method == 'PUT') {
            pushed = jsonDecode(request.body) as List<dynamic>;
          }
          return http.Response('[]', 200);
        }),
      );
      await storage.saveAiChats([chat('a'), chat('b')]);
      await storage.waitForPendingSync();
      expect(pushed, hasLength(2));
    });
  });

  group('R2 push de resumos coalescido', () {
    test('rajada de saves vira um PUT com o snapshot mais novo', () async {
      syncOn();
      final puts = <List<dynamic>>[];
      final storage = StorageService(
        client: MockClient((request) async {
          if (request.method == 'PUT') {
            puts.add(jsonDecode(request.body) as List<dynamic>);
          }
          return http.Response('[]', 200);
        }),
      );
      await storage.saveSummaries([summary('a', 'um')]);
      await storage.saveSummaries([summary('a', 'um'), summary('b', 'dois')]);
      await storage.saveSummaries([
        summary('a', 'um'),
        summary('b', 'dois'),
        summary('c', 'três'),
      ]);
      await storage.waitForPendingSync();
      expect(puts, hasLength(1));
      expect(puts.single, hasLength(3));
    });

    test('limpar o servidor descarta o snapshot coalescido', () async {
      syncOn();
      final puts = <({String path, String body})>[];
      final storage = StorageService(
        client: MockClient((request) async {
          if (request.method == 'PUT') {
            puts.add((path: request.url.path, body: request.body));
          }
          return http.Response('[]', 200);
        }),
      );
      // Popula o cache de config, como o app faz na inicialização.
      await storage.loadSyncConfig();
      await storage.saveSummaries([summary('a', 'não pode ressuscitar')]);
      final cleared = await storage.clearServer(
        const SyncConfig(enabled: true, serverUrl: 'http://sync.test'),
      );
      await storage.waitForPendingSync();
      expect(cleared, isTrue);
      final summaryPuts = puts.where((put) => put.path == '/api/summaries');
      expect(summaryPuts, hasLength(1));
      expect(summaryPuts.single.body, '[]');
    });
  });
}
