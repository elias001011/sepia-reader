import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/bookmark.dart';
import '../models/document_ai_chat.dart';
import '../models/document_summary.dart';
import '../models/folder_import.dart';
import '../models/library_document.dart';
import '../models/library_folder.dart';
import '../models/reading_voice.dart';
import '../models/syncable.dart';
import '../services/bundled_reader_fonts.dart';
import '../services/document_kind.dart';
import '../services/custom_fonts.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/document_chat.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_model_download_manager.dart';
import '../services/ai/local_summary_engine.dart';
import '../services/ai/summary_batch.dart';
import '../services/ai/summary_generation_manager.dart';
import '../services/storage_service.dart';
import '../services/tts/voice_download_manager.dart';
import '../services/tts/remote_speech_config.dart';
import '../services/update_checker.dart';
import '../services/sync_merge.dart';

/// Identifier of the welcome document, deliberately fixed rather than a
/// fresh UUID.
///
/// Every empty library seeds one, and a browser and a phone that both start
/// empty each used to seed their own — with different random ids, so syncing
/// merged them into two copies, then three. A constant id makes them the
/// same record, and merging collapses them.
const welcomeDocumentId = 'sepia.welcome.v1';

/// Outcome of a user-triggered sync, so the library can say what actually
/// happened instead of just spinning and stopping.
enum SyncRunResult { done, partial, failed, disabled }

/// Outcome of asking for a batch of summaries, so the confirmation
/// sheet can say why nothing started instead of failing silently.
enum SummaryBatchStartResult {
  started,

  /// More documents to generate than the batch cap: select fewer,
  /// nothing was truncated to fit.
  overCap,

  /// One batch at a time; the running one's detail is the way back.
  alreadyRunning,

  /// Everything selected would be skipped.
  nothingToGenerate,

  /// The AI is off, or Gemini has no key or no consent.
  notReady,
}

class AppController extends ChangeNotifier {
  AppController({StorageService? storage, UpdateChecker? updateChecker})
    : _storage = storage ?? StorageService(),
      updates = updateChecker ?? UpdateChecker();
  final StorageService _storage;

  /// Shared so screens do not each open their own, and so a test can hand
  /// in one that never touches the network.
  final UpdateChecker updates;

  /// Voice downloads live here, above any screen, so closing the sheet that
  /// started one does not take a several-hundred-megabyte install with it.
  final VoiceDownloadManager voiceDownloads = VoiceDownloadManager();
  final RemoteSpeechStore remoteSpeech = RemoteSpeechStore();
  final AiSummaryConfigStore aiSummaryConfig = AiSummaryConfigStore();

  /// Local summary-model downloads, above any screen like the voices:
  /// closing the settings sheet leaves a 1.1 GB download running.
  final LocalModelDownloadManager localModelDownloads =
      LocalModelDownloadManager();

  /// Summary generation also lives above its window: closing the window
  /// leaves it running; only its cancel button stops it.
  final SummaryGenerationManager summaryGeneration = SummaryGenerationManager();

  /// Chat answers run above the chat window the same way: closing it
  /// leaves the answer generating; only its cancel button stops it.
  final SummaryGenerationManager aiChatGeneration = SummaryGenerationManager();
  final Uuid _uuid = const Uuid();
  final List<LibraryDocument> _documents = [];
  final List<LibraryFolder> _folders = [];
  final List<ReadingBookmark> _bookmarks = [];
  final List<DocumentSummary> _summaries = [];
  final List<DocumentAiChat> _aiChats = [];

  /// Attached summaries left out of the latest answer because they did
  /// not fit the current provider's budget, per document. In-memory
  /// only: it explains one answer, it is not part of the saved chat.
  final Map<String, List<String>> _aiChatDroppedContext = {};

  /// The last attach-context plan per document, kept above the chat
  /// window like [_aiChatDroppedContext]: attaching generates missing
  /// summaries first, so closing the window mid-attach used to lose
  /// the outcome (attached / over-budget / unavailable) entirely.
  /// Cleared when a new question or attach starts, and on deletion.
  final Map<String, AiChatContextPlan> _aiChatAttachPlans = {};

  /// Documents with a chat question/attach between the running check
  /// and the job actually starting. Without this reservation, two
  /// rapid sends both pass the check while the first question is being
  /// saved and the question lands twice.
  final Set<String> _aiChatStarting = {};

  /// Documents an in-flight attach-context job touches besides its main
  /// document (the chosen ones, whose summaries it may generate), keyed
  /// by the main document. Deleting any of them must cancel the job,
  /// not just deleting the document the chat belongs to.
  final Map<String, Set<String>> _aiChatAttachInvolved = {};

  /// Cancels every AI job touching any of [documentIds]: summary
  /// generation, chat answers and attach-context jobs (including one
  /// whose main document is elsewhere but which is generating a
  /// summary for a deleted chosen document). Called before tombstoning
  /// so an in-flight result is discarded instead of landing after the
  /// deletion and reviving what the user just deleted.
  void _cancelAiJobsFor(Set<String> documentIds) {
    for (final id in documentIds) {
      // Discard, not just cancel: the document is going away, so a
      // lingering cancelled/failed job must not greet a reopened
      // window (or outlive the document it belonged to).
      summaryGeneration.discard(id);
      aiChatGeneration.discard(id);
      _aiChatDroppedContext.remove(id);
      _aiChatAttachPlans.remove(id);
    }
    for (final entry in _aiChatAttachInvolved.entries) {
      if (entry.value.any(documentIds.contains)) {
        aiChatGeneration.discard(entry.key);
      }
    }
  }

  /// Whether [document] is still exactly the version generation read.
  /// An answer/summary for an older version is never saved silently:
  /// the job ends as document-changed and the window says so.
  bool _documentUnchanged(LibraryDocument document) {
    final current = documentById(document.id);
    return current != null &&
        documentSummarySourceHash(current) ==
            documentSummarySourceHash(document);
  }

  /// The main document's saved summary for a chat prompt, or null when
  /// there is none or it is stale for [document]. A stale summary must
  /// never answer in silence: the chat falls back to extracting from
  /// the document parts instead of describing an older version.
  String? _freshSummaryText(LibraryDocument document) {
    final summary = summaryForDocument(document.id);
    if (summary == null || summary.isStaleFor(document)) return null;
    return summary.text;
  }

  List<String> aiChatDroppedContextTitles(String documentId) =>
      _aiChatDroppedContext[documentId] ?? const [];

  /// The outcome of the last attach for [documentId], or null when
  /// none ran (or a question/attach/deletion superseded it).
  AiChatContextPlan? aiChatAttachPlan(String documentId) =>
      _aiChatAttachPlans[documentId];
  AppSettings _settings = const AppSettings();
  bool _firstLibraryIntro = false;
  Future<SyncRunResult>? _syncInFlight;

  List<LibraryDocument>? _visibleDocuments;
  List<LibraryFolder>? _visibleFolders;
  DateTime? _mutationClock;

  List<LibraryDocument> get documents {
    final cached = _visibleDocuments;
    if (cached != null) return cached;
    final sorted = live(_documents)
      ..sort((a, b) {
        if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return _visibleDocuments = List.unmodifiable(sorted);
  }

  /// When each document was last opened on this device (see
  /// `StorageService.loadLastOpened`). Local only: never synced,
  /// never part of the document record.
  Map<String, DateTime> _lastOpened = {};

  Map<String, DateTime> get lastOpened => Map.unmodifiable(_lastOpened);

  DateTime? lastOpenedAt(String documentId) => _lastOpened[documentId];

  /// Records an opening for the library's "last opened" order. The
  /// in-memory record updates at once; persistence is best-effort and
  /// must never delay or block opening the document. No notification:
  /// the library refreshes when the editor closes, and nothing else
  /// reads this.
  void markDocumentOpened(String documentId, {DateTime? at}) {
    _lastOpened[documentId] = at ?? DateTime.now();
    // Prune openings of documents that are gone, so the record does
    // not grow forever with ids nothing can open again.
    final liveIds = {for (final document in live(_documents)) document.id};
    _lastOpened.removeWhere((id, _) => !liveIds.contains(id));
    unawaited(
      _storage.saveLastOpened(_lastOpened).catchError((Object error) {
        debugPrint('sepia: could not save last-opened record: $error');
      }),
    );
  }

  AppSettings get settings => _settings;
  bool get firstLibraryIntro => _firstLibraryIntro;

  List<LibraryFolder> get folders {
    final cached = _visibleFolders;
    if (cached != null) return cached;
    final sorted = live(_folders)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return _visibleFolders = List.unmodifiable(sorted);
  }

  List<LibraryFolder> foldersIn(String? parentId) => folders
      .where((folder) => folder.parentId == parentId)
      .toList(growable: false);

  List<LibraryDocument> documentsIn(String? folderId) => documents
      .where((document) => document.folderId == folderId)
      .toList(growable: false);

  List<ReadingBookmark> bookmarksForDocument(String documentId) {
    final matches =
        _bookmarks
            .where(
              (bookmark) =>
                  bookmark.documentId == documentId && !bookmark.isDeleted,
            )
            .toList()
          ..sort((a, b) => a.chunkIndex.compareTo(b.chunkIndex));
    return List.unmodifiable(matches);
  }

  /// The saved summary for [documentId], or null when none exists (or it was
  /// deleted). Reading it never calls the AI: regeneration is explicit.
  DocumentSummary? summaryForDocument(String documentId) {
    for (final summary in _summaries) {
      if (summary.documentId == documentId && !summary.isDeleted) {
        return summary;
      }
    }
    return null;
  }

  /// The saved AI chat for [documentId], or null when none exists (or it
  /// was deleted). Reading it never calls the AI.
  DocumentAiChat? aiChatForDocument(String documentId) {
    for (final chat in _aiChats) {
      if (chat.documentId == documentId && !chat.isDeleted) return chat;
    }
    return null;
  }

  bool _libraryUnreadable = false;

  /// True once, right after a start where the saved library could not be read
  /// and a copy was kept: the library screen tells the user, then clears it.
  bool takeLibraryUnreadableNotice() {
    final pending = _libraryUnreadable;
    _libraryUnreadable = false;
    return pending;
  }

  Future<void> initialize() async {
    // Only local persistence belongs on the path to the first frame. Once a
    // user enabled sync, the old startup awaited four network requests before
    // runApp(), leaving a release build on its black native launch surface
    // until they completed or timed out.
    _settings = await _storage.loadLocalSettings();
    await CustomFonts.load(selectedFamily: _settings.readerFont);
    if (!BundledReaderFonts.lazy) await loadReaderFont();
    _folders.addAll(await _storage.loadLocalFolders());
    _documents.addAll(await _storage.loadLocalDocuments());
    _libraryUnreadable = _storage.documentsUnreadable;
    _bookmarks.addAll(await _storage.loadLocalBookmarks());
    _summaries.addAll(await _storage.loadLocalSummaries());
    _aiChats.addAll(await _storage.loadLocalAiChats());
    _lastOpened = await _storage.loadLastOpened();
    _firstLibraryIntro = await _storage.claimFirstLibraryIntro();
    _observeMutationTimes();
    // "Empty" means no *live* documents: a library whose documents were all
    // deleted should still get the welcome document back.
    if (live(_documents).isEmpty) {
      final now = _nextMutationTime();
      final isEnglish = _usesEnglish;
      final welcome = LibraryDocument(
        id: welcomeDocumentId,
        title: isEnglish ? 'Welcome to Sépia' : 'Bem-vindo ao Sépia',
        extension: 'md',
        createdAt: now,
        updatedAt: now,
        content: isEnglish ? _welcomeDocumentEn : _welcomeDocumentPt,
      );
      // Replace rather than append: a tombstoned copy from an earlier
      // emptying is still in the list, and two records with the same id
      // would make the merge's behaviour depend on their order.
      final existing = _documents.indexWhere(
        (document) => document.id == welcomeDocumentId,
      );
      if (existing == -1) {
        _documents.add(welcome);
      } else {
        _documents[existing] = welcome;
      }
      await _storage.saveDocumentsLocally(_documents);
    }
  }

  /// Reconciles with the server after the interface is already visible.
  /// Failures stay non-fatal: local reading and editing must always open.
  Future<SyncRunResult> syncAfterLaunch() async {
    try {
      return await forceSync();
    } catch (error) {
      debugPrint('sepia: background startup sync failed: $error');
      return SyncRunResult.failed;
    }
  }

  Future<LibraryDocument> createDocument({
    required String title,
    String extension = 'md',
    String content = '',
    String? folderId,
  }) async {
    final document = _buildDocument(
      title: title,
      extension: extension,
      content: content,
      folderId: folderId,
    );
    _documents.add(document);
    try {
      await _persistDocument(document);
    } catch (_) {
      // The write never landed: keeping the document in memory would
      // show it in the library unsaved, and a later save would
      // persist a creation the user was told had failed.
      _documents.remove(document);
      _visibleDocuments = null;
      rethrow;
    }
    notifyListeners();
    return document;
  }

  /// Imports loose picked/dropped files as one batch: every document
  /// lands in memory first, then the library is written, pushed and
  /// announced once. Creating them one by one rewrote (and re-pushed)
  /// the whole library per file, like folder import never did.
  Future<int> importDocuments(
    List<({String title, String extension, String content})> files, {
    String? folderId,
  }) async {
    if (files.isEmpty) return 0;
    final created = <LibraryDocument>[];
    for (final file in files) {
      final document = _buildDocument(
        title: file.title,
        extension: file.extension,
        content: file.content,
        folderId: folderId,
      );
      _documents.add(document);
      created.add(document);
    }
    try {
      await _persistDocuments(changed: created);
    } catch (_) {
      // Same rollback as createDocument, for the whole batch: a
      // failed import must not leave its files in the library
      // unsaved, to surface (and persist) on the next save.
      _documents.removeWhere(created.contains);
      _visibleDocuments = null;
      rethrow;
    }
    notifyListeners();
    return files.length;
  }

  LibraryDocument _buildDocument({
    required String title,
    required String extension,
    required String content,
    String? folderId,
  }) {
    final now = _nextMutationTime();
    final ext = extension.replaceFirst('.', '').toLowerCase();
    final suffix = '.$ext';
    var cleanTitle = title.trim();
    if (cleanTitle.toLowerCase().endsWith(suffix)) {
      cleanTitle = cleanTitle.substring(0, cleanTitle.length - suffix.length);
    }
    return LibraryDocument(
      id: _uuid.v4(),
      title: cleanTitle.isEmpty
          ? (_usesEnglish ? 'Untitled' : 'Sem título')
          : cleanTitle,
      content: content,
      extension: ext,
      createdAt: now,
      updatedAt: now,
      folderId: folderId,
    );
  }

  Future<void> updateDocument(
    LibraryDocument document, {
    bool notify = true,
  }) async {
    final index = _liveDocumentIndex(document.id);
    if (index == -1) return;
    final updated = document.copyWith(updatedAt: _nextMutationTime());
    _documents[index] = updated;
    await _persistDocument(updated);
    if (notify) notifyListeners();
  }

  Future<void> renameDocument(String id, String name) async {
    final index = _liveDocumentIndex(id);
    if (index == -1) return;
    final document = _documents[index];
    final suffix = '.${document.extension}';
    var cleanTitle = name.trim();
    if (cleanTitle.toLowerCase().endsWith(suffix.toLowerCase())) {
      cleanTitle = cleanTitle.substring(0, cleanTitle.length - suffix.length);
    }
    cleanTitle = cleanTitle.trim();
    if (cleanTitle.isEmpty) return;
    _documents[index] = document.copyWith(
      title: cleanTitle,
      updatedAt: _nextMutationTime(),
    );
    await _persistDocument(_documents[index]);
    notifyListeners();
  }

  Future<void> deleteDocument(String id) async {
    final index = _liveDocumentIndex(id);
    if (index == -1) return;
    _cancelAiJobsFor({id});
    final now = _nextMutationTime();
    // Keep the record as a tombstone so the deletion reaches other devices,
    // but drop the body: a deleted long document should not keep sitting in
    // the synced payload for the whole retention window.
    _documents[index] = _documents[index].copyWith(
      content: '',
      updatedAt: now,
      deletedAt: now,
    );
    var hadBookmarks = false;
    for (var i = 0; i < _bookmarks.length; i++) {
      final bookmark = _bookmarks[i];
      if (bookmark.documentId != id || bookmark.isDeleted) continue;
      _bookmarks[i] = bookmark.copyWith(updatedAt: now, deletedAt: now);
      hadBookmarks = true;
    }
    final hadSummary = _tombstoneSummaries({id}, now);
    final changedChats = _tombstoneAiChats({id}, now);
    await _persistDocuments();
    if (hadBookmarks) await _persistBookmarks();
    if (hadSummary) await _persistSummaries();
    if (changedChats.isNotEmpty) {
      await _persistAiChats(changed: changedChats);
    }
    notifyListeners();
  }

  Future<void> toggleFavorite(String id) async {
    final index = _liveDocumentIndex(id);
    if (index == -1) return;
    _documents[index] = _documents[index].copyWith(
      isFavorite: !_documents[index].isFavorite,
      updatedAt: _nextMutationTime(),
    );
    await _persistDocument(_documents[index]);
    notifyListeners();
  }

  Future<LibraryFolder> createFolder({
    required String name,
    String? parentId,
  }) async {
    final folder = _createFolderInMemory(name: name, parentId: parentId);
    await _persistFolders();
    notifyListeners();
    return folder;
  }

  Future<void> renameFolder(String id, String name) async {
    final index = _liveFolderIndex(id);
    final cleanName = _cleanFolderName(name);
    if (index == -1 || cleanName.isEmpty) return;
    _folders[index] = _folders[index].copyWith(
      name: _uniqueFolderName(
        cleanName,
        _folders[index].parentId,
        exceptId: id,
      ),
      updatedAt: _nextMutationTime(),
    );
    await _persistFolders();
    notifyListeners();
  }

  Future<void> moveDocument(String documentId, String? folderId) async {
    final index = _liveDocumentIndex(documentId);
    if (index == -1) return;
    _documents[index] = _documents[index].copyWith(
      folderId: folderId,
      moveToRoot: folderId == null,
      updatedAt: _nextMutationTime(),
    );
    await _persistDocument(_documents[index]);
    notifyListeners();
  }

  /// Whether [parentId] is a legal new home for the folder [id]: not the
  /// folder itself and not one of its own descendants, or the move would
  /// splice the subtree out of the tree entirely.
  bool canMoveFolderInto(String id, String? parentId) =>
      parentId == null || !folderContents(id).folderIds.contains(parentId);

  Future<void> moveFolder(String id, String? parentId) async {
    final index = _liveFolderIndex(id);
    if (index == -1 || !canMoveFolderInto(id, parentId)) return;
    _folders[index] = _folders[index].copyWith(
      parentId: parentId,
      moveToRoot: parentId == null,
      name: _uniqueFolderName(_folders[index].name, parentId, exceptId: id),
      updatedAt: _nextMutationTime(),
    );
    await _persistFolders();
    notifyListeners();
  }

  /// Moves a mixed selection of folders and documents into [destinationParentId]
  /// in one pass. Folders that cannot legally land there (the destination is
  /// inside their own subtree) are left where they are.
  Future<void> moveEntries({
    Set<String> folderIds = const {},
    Set<String> documentIds = const {},
    required String? destinationParentId,
  }) async {
    final now = _nextMutationTime();
    var touchedFolders = false;
    for (final folderId in folderIds) {
      final index = _liveFolderIndex(folderId);
      if (index == -1 || !canMoveFolderInto(folderId, destinationParentId)) {
        continue;
      }
      _folders[index] = _folders[index].copyWith(
        parentId: destinationParentId,
        moveToRoot: destinationParentId == null,
        name: _uniqueFolderName(
          _folders[index].name,
          destinationParentId,
          exceptId: folderId,
        ),
        updatedAt: now,
      );
      touchedFolders = true;
    }
    var touchedDocuments = false;
    for (final documentId in documentIds) {
      final index = _liveDocumentIndex(documentId);
      if (index == -1) continue;
      _documents[index] = _documents[index].copyWith(
        folderId: destinationParentId,
        moveToRoot: destinationParentId == null,
        updatedAt: now,
      );
      touchedDocuments = true;
    }
    if (touchedFolders) await _persistFolders();
    if (touchedDocuments) await _persistDocuments();
    if (touchedFolders || touchedDocuments) notifyListeners();
  }

  /// Tombstones a mixed selection: each folder along with everything it
  /// holds (subfolders, documents, their bookmarks), plus the loose
  /// documents picked directly. Same rules as [deleteFolder], one pass.
  Future<void> deleteEntries({
    Set<String> folderIds = const {},
    Set<String> documentIds = const {},
  }) async {
    final now = _nextMutationTime();
    final doomedFolders = <String>{};
    final doomedDocuments = <String>{...documentIds};
    for (final folderId in folderIds) {
      if (_liveFolderIndex(folderId) == -1) continue;
      final contents = folderContents(folderId);
      doomedFolders.addAll(contents.folderIds);
      doomedDocuments.addAll(contents.documents.map((d) => d.id));
    }
    if (doomedFolders.isEmpty && doomedDocuments.isEmpty) return;
    _cancelAiJobsFor(doomedDocuments);
    for (var i = 0; i < _folders.length; i++) {
      if (doomedFolders.contains(_folders[i].id) && !_folders[i].isDeleted) {
        _folders[i] = _folders[i].copyWith(updatedAt: now, deletedAt: now);
      }
    }
    for (var i = 0; i < _documents.length; i++) {
      if (doomedDocuments.contains(_documents[i].id) &&
          !_documents[i].isDeleted) {
        _documents[i] = _documents[i].copyWith(
          content: '',
          updatedAt: now,
          deletedAt: now,
        );
      }
    }
    for (var i = 0; i < _bookmarks.length; i++) {
      if (doomedDocuments.contains(_bookmarks[i].documentId) &&
          !_bookmarks[i].isDeleted) {
        _bookmarks[i] = _bookmarks[i].copyWith(updatedAt: now, deletedAt: now);
      }
    }
    _tombstoneSummaries(doomedDocuments, now);
    final changedChats = _tombstoneAiChats(doomedDocuments, now);
    await Future.wait([
      _persistFolders(),
      _persistDocuments(),
      _persistBookmarks(),
      _persistSummaries(),
      _persistAiChats(changed: changedChats),
    ]);
    notifyListeners();
  }

  /// Every live document held by any of [folderIds] or their descendants,
  /// plus the loose [documentIds]. Used to expand a selection before an
  /// export.
  List<LibraryDocument> documentsForSelection({
    Set<String> folderIds = const {},
    Set<String> documentIds = const {},
  }) {
    final ids = <String>{...documentIds};
    for (final folderId in folderIds) {
      ids.addAll(folderContents(folderId).documents.map((d) => d.id));
    }
    return live(_documents)
        .where((document) => ids.contains(document.id))
        .toList(growable: false);
  }

  /// Everything a folder holds, transitively: the ids of the folder itself
  /// and every descendant folder, plus every live document inside any of
  /// them. Used both to warn before a delete and to carry it out.
  ({Set<String> folderIds, List<LibraryDocument> documents}) folderContents(
    String id,
  ) {
    final folderIds = <String>{id};
    var changed = true;
    while (changed) {
      changed = false;
      for (final folder in live(_folders)) {
        if (folder.parentId != null &&
            folderIds.contains(folder.parentId) &&
            folderIds.add(folder.id)) {
          changed = true;
        }
      }
    }
    final documents = live(_documents)
        .where((document) => folderIds.contains(document.folderId))
        .toList(growable: false);
    return (folderIds: folderIds, documents: documents);
  }

  /// Deletes a folder along with every subfolder and document it holds.
  ///
  /// Folders used to be undeletable while anything was inside them, which
  /// just moved the work onto the user: empty it by hand, folder by folder,
  /// before the delete would go through. The confirmation now names what is
  /// about to go, and this does the whole job in one pass. Everything is
  /// tombstoned rather than dropped, so the deletion still propagates to the
  /// other devices instead of the server pushing the records back.
  Future<void> deleteFolder(String id) async {
    if (_liveFolderIndex(id) == -1) return;
    final contents = folderContents(id);
    final now = _nextMutationTime();
    for (var i = 0; i < _folders.length; i++) {
      if (contents.folderIds.contains(_folders[i].id) &&
          !_folders[i].isDeleted) {
        _folders[i] = _folders[i].copyWith(updatedAt: now, deletedAt: now);
      }
    }
    final documentIds = contents.documents.map((d) => d.id).toSet();
    _cancelAiJobsFor(documentIds);
    for (var i = 0; i < _documents.length; i++) {
      if (documentIds.contains(_documents[i].id) && !_documents[i].isDeleted) {
        // Drop the body along with the tombstone, like [deleteDocument] and
        // [deleteEntries] do — a folder full of long documents should not
        // keep sitting in the synced payload for the whole retention window.
        _documents[i] = _documents[i].copyWith(
          content: '',
          updatedAt: now,
          deletedAt: now,
        );
      }
    }
    for (var i = 0; i < _bookmarks.length; i++) {
      if (documentIds.contains(_bookmarks[i].documentId) &&
          !_bookmarks[i].isDeleted) {
        _bookmarks[i] = _bookmarks[i].copyWith(updatedAt: now, deletedAt: now);
      }
    }
    _tombstoneSummaries(documentIds, now);
    final changedChats = _tombstoneAiChats(documentIds, now);
    await Future.wait([
      _persistFolders(),
      _persistDocuments(),
      _persistBookmarks(),
      _persistSummaries(),
      _persistAiChats(changed: changedChats),
    ]);
    notifyListeners();
  }

  /// Imports a picked folder tree. [rejected] counts files that looked
  /// importable by name but turned out to hold binary data — see
  /// [isBinaryPayload].
  Future<({int imported, int rejected})> importFolder(
    FolderImportSelection selection, {
    String? parentId,
  }) async {
    if (selection.files.isEmpty) return (imported: 0, rejected: 0);
    final root = _createFolderInMemory(
      name: selection.folderName,
      parentId: parentId,
    );
    final folderIds = <String, String>{'': root.id};
    // Every folder this import creates, so a run that imports nothing (all
    // files turned out to be binary) can be rolled back instead of leaving
    // an empty folder tree behind and syncing it up.
    final createdFolderIds = <String>{root.id};
    var imported = 0;
    var rejected = 0;

    for (final file in selection.files) {
      if (isBinaryPayload(file.bytes)) {
        rejected++;
        continue;
      }
      final parts = file.relativePath
          .replaceAll('\\', '/')
          .split('/')
          .where((part) => part.trim().isNotEmpty)
          .toList();
      if (parts.isEmpty) continue;
      final filename = parts.removeLast();
      var currentPath = '';
      var currentFolderId = root.id;
      for (final segment in parts) {
        currentPath = currentPath.isEmpty ? segment : '$currentPath/$segment';
        currentFolderId = folderIds.putIfAbsent(currentPath, () {
          final created = _createFolderInMemory(
            name: segment,
            parentId: currentFolderId,
          );
          createdFolderIds.add(created.id);
          return created.id;
        });
      }
      final nameParts = filename.split('.');
      final extension = nameParts.length > 1
          ? nameParts.removeLast().toLowerCase()
          : 'txt';
      final title = nameParts.join('.');
      _createDocumentInMemory(
        title: title,
        extension: extension,
        content: utf8.decode(file.bytes, allowMalformed: true),
        folderId: currentFolderId,
      );
      imported++;
    }

    if (imported == 0) {
      // Nothing landed: undo the folders we speculatively created so the
      // library (and the server) are left exactly as before.
      _folders.removeWhere((folder) => createdFolderIds.contains(folder.id));
      return (imported: 0, rejected: rejected);
    }

    await _persistLibrary();
    notifyListeners();
    return (imported: imported, rejected: rejected);
  }

  LibraryDocument? documentById(String id) {
    final index = _liveDocumentIndex(id);
    return index == -1 ? null : _documents[index];
  }

  /// Index into the raw list, skipping tombstones so a stale screen cannot
  /// revive a document that was deleted elsewhere.
  int _liveDocumentIndex(String id) => _documents.indexWhere(
    (document) => document.id == id && !document.isDeleted,
  );

  int _liveFolderIndex(String id) =>
      _folders.indexWhere((folder) => folder.id == id && !folder.isDeleted);

  LibraryFolder? folderById(String id) {
    final index = _liveFolderIndex(id);
    return index == -1 ? null : _folders[index];
  }

  List<LibraryFolder> folderPath(String? folderId) {
    final path = <LibraryFolder>[];
    final seen = <String>{};
    var currentId = folderId;
    while (currentId != null && seen.add(currentId)) {
      final folder = folderById(currentId);
      if (folder == null) break;
      path.insert(0, folder);
      currentId = folder.parentId;
    }
    return path;
  }

  int folderDocumentCount(String folderId) {
    final ids = <String>{folderId};
    var changed = true;
    while (changed) {
      changed = false;
      for (final folder in live(_folders)) {
        if (folder.parentId != null &&
            ids.contains(folder.parentId) &&
            ids.add(folder.id)) {
          changed = true;
        }
      }
    }
    return live(_documents)
        .where((document) => ids.contains(document.folderId))
        .length;
  }

  Future<ReadingBookmark> addBookmark(
    String documentId, {
    required int chunkIndex,
    double alignment = 0,
    required String excerpt,
  }) async {
    final bookmark = ReadingBookmark(
      id: _uuid.v4(),
      documentId: documentId,
      chunkIndex: chunkIndex,
      alignment: alignment,
      excerpt: excerpt,
      createdAt: _nextMutationTime(),
    );
    _bookmarks.add(bookmark);
    await _persistBookmarks();
    notifyListeners();
    return bookmark;
  }

  Future<void> removeBookmark(String id) async {
    final index = _bookmarks.indexWhere(
      (bookmark) => bookmark.id == id && !bookmark.isDeleted,
    );
    if (index == -1) return;
    final now = _nextMutationTime();
    _bookmarks[index] = _bookmarks[index].copyWith(
      updatedAt: now,
      deletedAt: now,
    );
    await _persistBookmarks();
    notifyListeners();
  }

  /// How many summaries may generate at once for [config]: the
  /// on-device model is one resident model (memory), Gemini gets two
  /// — its chunks are already sequential, and more only walks towards
  /// the 429 this app does not retry.
  static int _summaryParallelLimit(AiSummaryConfig config) =>
      config.mode == AiSummaryMode.local ? 1 : 2;

  static bool _summaryConfigReady(AiSummaryConfig config) =>
      config.geminiReady || config.mode == AiSummaryMode.local;

  /// Starts generating [document]'s summary in the background. Safe to
  /// call while one is already running for the same document: the
  /// running job wins and no second AI call is made. During a batch
  /// it joins the same queue behind the batch (3.0) instead of
  /// running alongside it.
  void startSummaryGeneration({
    required LibraryDocument document,
    required AiSummaryConfig config,
    required String localeTag,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) {
    summaryGeneration.start(
      document.id,
      _summaryRun(
        document: document,
        config: config,
        localeTag: localeTag,
        client: client,
        localEngine: localEngine,
        inBatch: false,
      ),
      parallelLimit: _summaryParallelLimit(config),
      title: document.title,
    );
  }

  /// Classifies [documents] for a batch against the library as it is
  /// now. The confirmation sheet shows this; [startSummaryBatch]
  /// recomputes it, so a document deleted or summarized while the
  /// sheet was open is never generated on the sheet's stale word.
  SummaryBatchPlan summaryBatchPlan(
    List<LibraryDocument> documents, {
    required bool includeStale,
  }) {
    // One map for the whole selection: a linear summary lookup per
    // document made classifying a giant folder quadratic on the UI
    // thread before the hash budget even came into it.
    final summariesById = {
      for (final summary in _summaries)
        if (!summary.isDeleted) summary.documentId: summary,
    };
    return planSummaryBatch(
      documents,
      includeStale: includeStale,
      summaryFor: (id) => summariesById[id],
      isGenerating: summaryGeneration.isActive,
    );
  }

  /// Starts a batch of summaries for the expanded selection (3.0).
  /// The plan is recomputed here and the cap enforced here: over
  /// [summaryBatchCap] documents to generate, nothing starts and
  /// nothing is truncated — the sheet asks for a smaller selection.
  SummaryBatchStartResult startSummaryBatch({
    required List<LibraryDocument> documents,
    required bool includeStale,
    required AiSummaryConfig config,
    required String localeTag,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) {
    if (summaryGeneration.hasActiveBatch) {
      return SummaryBatchStartResult.alreadyRunning;
    }
    if (!_summaryConfigReady(config)) {
      return SummaryBatchStartResult.notReady;
    }
    final plan = summaryBatchPlan(documents, includeStale: includeStale);
    // A truncated plan with stale included never starts: the
    // unclassified tail could bust the cap. With stale excluded
    // the tail is skip either way (up to date or stale-excluded),
    // the new ones are counted exactly, and the cap still holds.
    if (plan.overCap || (plan.truncated && includeStale)) {
      return SummaryBatchStartResult.overCap;
    }
    if (plan.generateCount == 0) {
      return SummaryBatchStartResult.nothingToGenerate;
    }
    final started = summaryGeneration.startBatch([
      for (final entry in plan.entries)
        if (entry.category.generates)
          SummaryBatchEntry.generate(
            documentId: entry.document.id,
            title: entry.document.title,
            run: _summaryRun(
              document: entry.document,
              config: config,
              localeTag: localeTag,
              client: client,
              localEngine: localEngine,
              inBatch: true,
            ),
          )
        else
          SummaryBatchEntry.skipped(
            documentId: entry.document.id,
            title: entry.document.title,
            skipReason: entry.category.skipReason!,
          ),
    ], parallelLimit: _summaryParallelLimit(config));
    return started
        ? SummaryBatchStartResult.started
        : SummaryBatchStartResult.alreadyRunning;
  }

  /// Retries the finished batch's failed lines from the documents as
  /// they are now. A line whose document gained a fresh summary, was
  /// emptied or is already generating settles as skipped; a deleted
  /// document's line settles as cancelled. Returns false when there
  /// is nothing retryable or the AI is not configured — the sheet
  /// sends the user to the settings instead of generating.
  bool retrySummaryBatch({
    required AiSummaryConfig config,
    required String localeTag,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) {
    final batch = summaryGeneration.batch;
    if (batch == null || batch.isActive || batch.failedCount == 0) {
      return false;
    }
    if (!_summaryConfigReady(config)) return false;
    final runs = <String, SummaryRun>{};
    final skips = <String, SummarySkipReason>{};
    for (final item in batch.items) {
      if (item.state != SummaryGenerationState.failed) continue;
      final document = documentById(item.documentId);
      if (document == null) continue;
      final plan = summaryBatchPlan([document], includeStale: true);
      final entry = plan.entries.single;
      if (entry.category.generates) {
        runs[document.id] = _summaryRun(
          document: document,
          config: config,
          localeTag: localeTag,
          client: client,
          localEngine: localEngine,
          inBatch: true,
        );
      } else {
        skips[document.id] = entry.category.skipReason!;
      }
    }
    return summaryGeneration.retryBatch(
      runs: runs,
      skips: skips,
      parallelLimit: _summaryParallelLimit(config),
    );
  }

  /// One summary generation, shared by the individual path and every
  /// batch line. [document] is the snapshot the user confirmed; what
  /// is revalidated when the job actually starts (it may have waited
  /// in the queue):
  ///
  /// - the document still exists — deleted meanwhile settles as
  ///   cancelled, and the save checks keep a tombstone from reviving;
  /// - a batch line whose document gained a fresh summary meanwhile
  ///   is done without a call;
  /// - a document edited since the snapshot fails as changed without
  ///   spending a call on a version whose summary would be discarded
  ///   at save time anyway;
  /// - the AI config is still ready in the same mode — consent
  ///   revoked, key removed or mode switched while queued stops the
  ///   job as not-configured, which a batch treats as fatal for its
  ///   pending lines. An individual job that starts at once keeps the
  ///   config its window just loaded, as before; only a job that
  ///   waited (batch lines always) reloads it.
  SummaryRun _summaryRun({
    required LibraryDocument document,
    required AiSummaryConfig config,
    required String localeTag,
    required bool inBatch,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) {
    // Stamped when the user asked, not when the queue reaches it: a
    // summary tombstone newer than this (deleted while queued, here
    // or synced from another device) discards the result at save.
    final generationStartedAt = _nextMutationTime();
    return (token, onProgress, _) async {
      token.throwIfCancelled();
      final current = documentById(document.id);
      if (current == null) {
        throw const SummaryException(SummaryFailure.cancelled);
      }
      if (inBatch) {
        final summary = summaryForDocument(document.id);
        if (summary != null && !summary.isStaleFor(current)) return true;
      }
      if (documentSummarySourceHash(current) !=
          documentSummarySourceHash(document)) {
        return false;
      }
      var effective = config;
      final waited =
          summaryGeneration.jobFor(document.id)?.waitedInQueue ?? false;
      if (inBatch || waited) {
        effective = await aiSummaryConfig.load();
        if (effective.mode != config.mode || !_summaryConfigReady(effective)) {
          throw const SummaryException(SummaryFailure.notConfigured);
        }
        token.throwIfCancelled();
      }
      final String text;
      final String provider;
      final String model;
      if (effective.mode == AiSummaryMode.local) {
        final localModel = localSummaryModelById(effective.localModelId);
        final engine = localEngine ?? createLocalSummaryEngine();
        if (inBatch || waited) {
          // The model deleted mid-batch is a configuration loss, not
          // twenty per-document failures.
          if (!await engine.isInstalled(localModel)) {
            throw const SummaryException(SummaryFailure.notConfigured);
          }
          token.throwIfCancelled();
        }
        text = await engine.summarize(
          document,
          model: localModel,
          localeTag: localeTag,
          cancelToken: token,
          onProgress: onProgress,
        );
        provider = 'local';
        model = localModel.label;
      } else {
        text = await (client ?? GeminiSummaryClient()).summarize(
          document,
          config: effective,
          localeTag: localeTag,
          cancelToken: token,
          onProgress: onProgress,
        );
        provider = 'gemini';
        model = effective.geminiModel.trim();
      }
      token.throwIfCancelled();
      return saveDocumentSummary(
        document: document,
        text: text,
        locale: localeTag,
        provider: provider,
        model: model,
        generationStartedAt: generationStartedAt,
      );
    };
  }

  /// [generationStartedAt] is when the generation that produced [text]
  /// began. A summary tombstone newer than that means the user deleted
  /// the summary (or the document) while generation ran: the result is
  /// discarded instead of reviving what was just deleted. A tombstone
  /// older than the start is a summary deleted before regenerating,
  /// which the new text legitimately replaces.
  Future<bool> saveDocumentSummary({
    required LibraryDocument document,
    required String text,
    required String locale,
    required String provider,
    required String model,
    DateTime? generationStartedAt,
  }) async {
    final current = documentById(document.id);
    if (current == null ||
        documentSummarySourceHash(current) !=
            documentSummarySourceHash(document)) {
      return false;
    }
    final existingIndex = _summaries.indexWhere(
      (summary) => summary.documentId == document.id,
    );
    if (generationStartedAt != null && existingIndex != -1) {
      final existing = _summaries[existingIndex];
      if (existing.isDeleted &&
          (existing.deletedAt ?? existing.updatedAt).isAfter(
            generationStartedAt,
          )) {
        return false;
      }
    }
    final now = _nextMutationTime();
    final summary = DocumentSummary(
      documentId: document.id,
      text: text,
      locale: locale,
      provider: provider,
      model: model,
      sourceHash: documentSummarySourceHash(document),
      createdAt: existingIndex == -1 || _summaries[existingIndex].isDeleted
          ? now
          : _summaries[existingIndex].createdAt,
      updatedAt: now,
    );
    if (existingIndex == -1) {
      _summaries.add(summary);
    } else {
      _summaries[existingIndex] = summary;
    }
    await _persistSummaries();
    notifyListeners();
    return true;
  }

  Future<void> deleteDocumentSummary(String documentId) async {
    // A summary still generating for this document is discarded, not
    // saved over the tombstone when it lands. The tombstone is left
    // (or refreshed) even when no summary was saved yet, so its date
    // is what generation paths compare against their start.
    summaryGeneration.discard(documentId);
    final now = _nextMutationTime();
    final index = _summaries.indexWhere(
      (summary) => summary.documentId == documentId,
    );
    if (index == -1) {
      _summaries.add(
        DocumentSummary(
          documentId: documentId,
          text: '',
          locale: '',
          provider: '',
          model: '',
          sourceHash: '',
          createdAt: now,
          updatedAt: now,
          deletedAt: now,
        ),
      );
    } else {
      _summaries[index] = _summaries[index].copyWith(
        updatedAt: now,
        deletedAt: now,
      );
    }
    await _persistSummaries();
    notifyListeners();
  }

  bool _tombstoneSummaries(Set<String> documentIds, DateTime now) {
    var changed = false;
    for (var i = 0; i < _summaries.length; i++) {
      final summary = _summaries[i];
      if (!documentIds.contains(summary.documentId) || summary.isDeleted) {
        continue;
      }
      _summaries[i] = summary.copyWith(updatedAt: now, deletedAt: now);
      changed = true;
    }
    return changed;
  }

  /// Tombstones the chats of [documentIds], returning the records
  /// that changed so the push can carry only those.
  List<DocumentAiChat> _tombstoneAiChats(
    Set<String> documentIds,
    DateTime now,
  ) {
    final changed = <DocumentAiChat>[];
    for (var i = 0; i < _aiChats.length; i++) {
      final chat = _aiChats[i];
      if (!documentIds.contains(chat.documentId) || chat.isDeleted) continue;
      _aiChats[i] = chat.copyWith(updatedAt: now, deletedAt: now);
      changed.add(_aiChats[i]);
    }
    return changed;
  }

  Future<void> deleteDocumentAiChat(String documentId) async {
    // Same for a chat answer/attach still generating: it must not
    // resurrect the conversation the user just deleted. Like the
    // summary, the tombstone is left/refreshed even with no saved
    // chat yet, so in-flight attach jobs can date-check against it.
    aiChatGeneration.discard(documentId);
    _aiChatDroppedContext.remove(documentId);
    _aiChatAttachPlans.remove(documentId);
    final now = _nextMutationTime();
    final index = _aiChats.indexWhere((chat) => chat.documentId == documentId);
    if (index == -1) {
      _aiChats.add(
        DocumentAiChat(
          documentId: documentId,
          messages: const [],
          contextAttachments: const [],
          createdAt: now,
          updatedAt: now,
          deletedAt: now,
        ),
      );
    } else {
      _aiChats[index] = _aiChats[index].copyWith(
        updatedAt: now,
        deletedAt: now,
      );
    }
    await _persistAiChats(
      changed: [index == -1 ? _aiChats.last : _aiChats[index]],
    );
    notifyListeners();
  }

  /// Appends [message] to the document's chat, creating it if needed.
  /// Returns false when the document was deleted meanwhile.
  ///
  /// A deleted chat is replaced by a fresh empty one — like
  /// [saveDocumentSummary] replaces a deleted summary — when the user
  /// asks again ([reviveDeleted], for the user's own question).
  /// Background answers pass false: an answer landing after the user
  /// deleted the chat must not resurrect the conversation.
  Future<bool> _appendAiChatMessage(
    String documentId,
    AiChatMessage message, {
    bool reviveDeleted = false,
  }) async {
    if (documentById(documentId) == null) return false;
    final now = _nextMutationTime();
    final index = _aiChats.indexWhere((chat) => chat.documentId == documentId);
    if (index == -1 || _aiChats[index].isDeleted) {
      if (index != -1 && !reviveDeleted) return false;
      final fresh = DocumentAiChat(
        documentId: documentId,
        messages: [message],
        contextAttachments: const [],
        createdAt: now,
        updatedAt: now,
      );
      if (index == -1) {
        _aiChats.add(fresh);
      } else {
        _aiChats[index] = fresh;
      }
    } else {
      final chat = _aiChats[index];
      _aiChats[index] = chat.copyWith(
        messages: [...chat.messages, message],
        updatedAt: now,
      );
    }
    await _persistAiChats(
      changed: [index == -1 ? _aiChats.last : _aiChats[index]],
    );
    notifyListeners();
    return true;
  }

  /// Generate callbacks for the configured provider. The batch path
  /// keeps a local model loaded across an extraction round instead of
  /// reloading it per document part.
  ({
    Future<String> Function(String) generate,
    Future<List<String>> Function(List<String>) generateBatch,
    Future<String> Function(String, String)? generateWithPrefix,
  })
  _aiGenerators({
    required AiSummaryConfig config,
    required SummaryCancelToken token,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) {
    if (config.mode == AiSummaryMode.local) {
      final engine = localEngine ?? createLocalSummaryEngine();
      final model = localSummaryModelById(config.localModelId);
      Future<List<String>> batch(List<String> prompts) => engine.generateTexts(
        model: model,
        prompts: prompts,
        cancelToken: token,
      );
      return (
        generate: (prompt) async => (await batch([prompt])).single,
        generateBatch: batch,
        // No provider cache on-device; the model itself is the cache.
        generateWithPrefix: null,
      );
    }
    final gemini = client ?? GeminiSummaryClient();
    Future<String> generate(String prompt) =>
        gemini.generateText(config, prompt, cancelToken: token);
    return (
      generate: generate,
      generateBatch: (prompts) async => [
        for (final prompt in prompts) await generate(prompt),
      ],
      generateWithPrefix: (prefix, suffix) =>
          gemini.generateTextWithCachedPrefix(
            config,
            prefix: prefix,
            suffix: suffix,
            cancelToken: token,
          ),
    );
  }

  ({String provider, String model, int budgetChars}) _aiChatProvider(
    AiSummaryConfig config,
  ) => config.mode == AiSummaryMode.local
      ? (
          provider: 'local',
          model: localSummaryModelById(config.localModelId).label,
          budgetChars: aiChatBudgetChars(
            local: true,
            localChunkChars: localSummaryModelById(config.localModelId)
                .chunkChars,
          ),
        )
      : (
          provider: 'gemini',
          model: config.geminiModel.trim(),
          budgetChars: aiChatBudgetChars(local: false),
        );

  /// Asks [question] about [document] in its saved chat. The question is
  /// saved immediately; the answer generates in the background above the
  /// chat window and is appended when ready. Safe to call while an
  /// answer is already running: the running job wins.
  ///
  /// With [retryLastQuestion], no new user message is appended — the
  /// last saved question is answered again (after a failure/cancel, or
  /// after attaching more context).
  ///
  /// Returns whether the question was accepted and generation started.
  /// False means refused (an answer is already running, or the
  /// document/chat went away): the caller must not clear the typed
  /// question as if it had been sent.
  Future<bool> startAiChatQuestion({
    required LibraryDocument document,
    required AiSummaryConfig config,
    required String localeTag,
    required String question,
    String? excerpt,
    bool retryLastQuestion = false,
    bool forceFullDocument = false,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) async {
    if (aiChatGeneration.isRunning(document.id) ||
        !_aiChatStarting.add(document.id)) {
      return false;
    }
    try {
      return await _startAiChatQuestion(
        document: document,
        config: config,
        localeTag: localeTag,
        question: question,
        excerpt: excerpt,
        retryLastQuestion: retryLastQuestion,
        forceFullDocument: forceFullDocument,
        client: client,
        localEngine: localEngine,
      );
    } finally {
      _aiChatStarting.remove(document.id);
    }
  }

  Future<bool> _startAiChatQuestion({
    required LibraryDocument document,
    required AiSummaryConfig config,
    required String localeTag,
    required String question,
    String? excerpt,
    bool retryLastQuestion = false,
    bool forceFullDocument = false,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) async {
    _aiChatDroppedContext.remove(document.id);
    _aiChatAttachPlans.remove(document.id);
    final chatBefore = aiChatForDocument(document.id);
    // On a retry the last saved question is the question being asked
    // again, passed separately below: leaving it in the history too
    // would put it in the prompt twice.
    final retryOfId = retryLastQuestion
        ? chatBefore?.lastUserMessage?.id
        : null;
    final history = [
      for (final message in chatBefore?.messages ?? const <AiChatMessage>[])
        if (message.id != retryOfId) message,
    ];
    final attachments =
        chatBefore?.contextAttachments ?? const <AiChatContextAttachment>[];
    if (!retryLastQuestion) {
      final saved = await _appendAiChatMessage(
        document.id,
        AiChatMessage(
          id: _uuid.v4(),
          role: AiChatRole.user,
          // Capped at save time, with the prompt's own ceilings: the
          // saved/synced chat must not carry a pasted book forever
          // just because the prompt would have cut it anyway.
          text: capAiChatText(question.trim(), aiChatMaxQuestionChars),
          excerpt: (excerpt?.trim().isEmpty ?? true)
              ? null
              : capAiChatText(excerpt!.trim(), aiChatMaxExcerptChars),
          createdAt: _nextMutationTime(),
        ),
        reviveDeleted: true,
      );
      if (!saved) return false;
    }
    aiChatGeneration.dismiss(document.id);
    final provider = _aiChatProvider(config);
    aiChatGeneration.start(document.id, (token, onProgress, onPhase) async {
      onPhase(null);
      final generators = _aiGenerators(
        config: config,
        token: token,
        client: client,
        localEngine: localEngine,
      );
      final raw = await answerDocumentQuestion(
        document: document,
        summaryText: _freshSummaryText(document),
        attachments: attachments,
        history: history,
        question: question,
        excerpt: excerpt,
        localeTag: localeTag,
        budgetChars: provider.budgetChars,
        generate: generators.generate,
        generateBatch: generators.generateBatch,
        generateWithPrefix: generators.generateWithPrefix,
        forceFullDocument: forceFullDocument,
        onProgress: onProgress,
        onAttachmentsDropped: (titles) =>
            _aiChatDroppedContext[document.id] = titles,
      );
      final parsed = parseAiChatAnswer(raw);
      if (parsed.text.isEmpty &&
          !parsed.needsContext &&
          !parsed.needsFullDocument) {
        throw const SummaryException(SummaryFailure.emptyResult);
      }
      // A marker-only answer still carries its request: save it with
      // the admission it skipped, so the button has a message to
      // live on instead of a generic error.
      final answerText = parsed.text.isEmpty
          ? (localeTag.startsWith('pt')
                ? 'Não sei a partir do material que recebi.'
                : 'I do not know from the material I received.')
          : parsed.text;
      token.throwIfCancelled();
      // Edited while generating: this answer describes a version
      // that no longer exists. Discard it (the job reports
      // document-changed and offers a retry), like a summary.
      if (!_documentUnchanged(document)) return false;
      return _appendAiChatMessage(
        document.id,
        AiChatMessage(
          id: _uuid.v4(),
          role: AiChatRole.assistant,
          text: answerText,
          needsContext: parsed.needsContext,
          needsFullDocument: parsed.needsFullDocument,
          provider: provider.provider,
          model: provider.model,
          createdAt: _nextMutationTime(),
        ),
      );
    });
    return true;
  }

  /// Attaches [chosen] documents to the chat as additional context —
  /// always their summaries, never the full text, because questions
  /// about the main document already spend most of the budget.
  /// Documents without a saved summary get one generated first (and
  /// saved as their normal summary), sequentially, with the job's
  /// progress showing how many are left. Summaries that would overflow
  /// the attachment budget are left out and reported in the returned
  /// plan, never truncated. Afterwards the last question is re-asked
  /// automatically with the new context.
  ///
  /// Returns null when a chat answer is already running.
  Future<AiChatContextPlan?> attachAiChatContext({
    required LibraryDocument document,
    required AiSummaryConfig config,
    required String localeTag,
    required List<LibraryDocument> chosen,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) async {
    if (aiChatGeneration.isRunning(document.id) ||
        !_aiChatStarting.add(document.id)) {
      return null;
    }
    try {
      return await _attachAiChatContext(
        document: document,
        config: config,
        localeTag: localeTag,
        chosen: chosen,
        client: client,
        localEngine: localEngine,
      );
    } finally {
      _aiChatStarting.remove(document.id);
    }
  }

  Future<AiChatContextPlan?> _attachAiChatContext({
    required LibraryDocument document,
    required AiSummaryConfig config,
    required String localeTag,
    required List<LibraryDocument> chosen,
    GeminiSummaryClient? client,
    LocalSummaryEngine? localEngine,
  }) async {
    _aiChatDroppedContext.remove(document.id);
    _aiChatAttachPlans.remove(document.id);
    final provider = _aiChatProvider(config);
    // Everything this job saves is date-checked against tombstones
    // newer than this stamp: deleting the chat, a chosen document or
    // its summary mid-attach must not be undone when the job lands.
    final attachStartedAt = _nextMutationTime();
    AiChatContextPlan? plan;
    aiChatGeneration.dismiss(document.id);
    final involved = <String>{
      document.id,
      for (final candidate in chosen) candidate.id,
    };
    _aiChatAttachInvolved[document.id] = involved;
    aiChatGeneration.start(document.id, (token, onProgress, onPhase) async {
      // Generate the missing summaries first, one at a time: parallel
      // local generations would fight over memory, and sequential keeps
      // the progress honest.
      // Missing or stale summaries are (re)generated first: attaching
      // a summary of an older version of the document would quietly
      // answer from text that no longer exists.
      final missing = [
        for (final candidate in chosen)
          if (summaryForDocument(candidate.id) == null ||
              summaryForDocument(candidate.id)!.isStaleFor(candidate))
            candidate,
      ];
      final unavailableIds = <String>{};
      if (missing.isNotEmpty) {
        onPhase('summaries');
        for (var i = 0; i < missing.length; i++) {
          token.throwIfCancelled();
          onProgress(i, missing.length);
          final candidate = missing[i];
          // A summary for this document may already be queued or
          // generating (batch or individual): wait for that job and
          // reuse its result instead of paying for a second call
          // for the same summary. Cancelling the attach still works
          // while waiting.
          while (summaryGeneration.isActive(candidate.id)) {
            token.throwIfCancelled();
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          token.throwIfCancelled();
          // Freshness is judged against the document as it is now,
          // not the picker snapshot: edited meanwhile, the summary
          // the waited job saved is for the current text.
          final current = documentById(candidate.id);
          if (current == null) {
            unavailableIds.add(candidate.id);
            onProgress(i + 1, missing.length);
            continue;
          }
          final existing = summaryForDocument(candidate.id);
          if (existing != null && !existing.isStaleFor(current)) {
            onProgress(i + 1, missing.length);
            continue;
          }
          final String text;
          if (config.mode == AiSummaryMode.local) {
            final model = localSummaryModelById(config.localModelId);
            text = await (localEngine ?? createLocalSummaryEngine()).summarize(
              current,
              model: model,
              localeTag: localeTag,
              cancelToken: token,
            );
          } else {
            text = await (client ?? GeminiSummaryClient()).summarize(
              current,
              config: config,
              localeTag: localeTag,
              cancelToken: token,
            );
          }
          token.throwIfCancelled();
          final savedSummary = await saveDocumentSummary(
            document: current,
            text: text,
            locale: localeTag,
            provider: provider.provider,
            model: provider.model,
            generationStartedAt: attachStartedAt,
          );
          if (!savedSummary) {
            // Deleted or edited while its summary generated: reported
            // as unavailable, not as a context-budget problem.
            unavailableIds.add(candidate.id);
          }
          onProgress(i + 1, missing.length);
        }
      }
      onPhase(null);
      // Final revalidation, against the documents as they are now —
      // not the picker snapshot: one edited (or deleted, or with its
      // summary deleted) while another candidate's summary generated
      // must not attach a summary of a version that no longer exists.
      // It is reported unavailable, never as an over-budget problem.
      final currentChosen = <LibraryDocument>[];
      final freshSummaries = <String, String>{};
      for (final candidate in chosen) {
        final current = documentById(candidate.id);
        final summary = summaryForDocument(candidate.id);
        if (current == null || summary == null || summary.isStaleFor(current)) {
          unavailableIds.add(candidate.id);
          // Keep the snapshot in the plan so the title is reported.
          currentChosen.add(candidate);
        } else {
          currentChosen.add(current);
          freshSummaries[candidate.id] = summary.text;
        }
      }
      final chat = aiChatForDocument(document.id);
      plan = planAiChatContext(
        chosen: currentChosen,
        summaryTextByDocumentId: freshSummaries,
        alreadyAttachedIds: {
          for (final attachment
              in chat?.contextAttachments ?? const <AiChatContextAttachment>[])
            attachment.documentId,
        },
        alreadyAttachedChars: chat?.attachedContextChars ?? 0,
        budgetChars: aiChatAttachmentBudgetChars(provider.budgetChars),
        now: _nextMutationTime(),
        unavailableIds: unavailableIds,
      );
      // Kept in the controller, not returned only to a possibly
      // closed window: reopening the chat shows the outcome. Not
      // when the document/chat was deleted meanwhile, though: that
      // deletion already cleared the slot on purpose.
      final chatEntry = _aiChats
          .where((entry) => entry.documentId == document.id)
          .firstOrNull;
      final chatDeletedMeanwhile =
          chatEntry != null &&
          chatEntry.isDeleted &&
          (chatEntry.deletedAt ?? chatEntry.updatedAt).isAfter(attachStartedAt);
      if (documentById(document.id) != null && !chatDeletedMeanwhile) {
        _aiChatAttachPlans[document.id] = plan!;
      }
      if (plan!.attachments.isEmpty) return true;
      if (documentById(document.id) == null) return false;
      token.throwIfCancelled();
      final now = _nextMutationTime();
      final index = _aiChats.indexWhere(
        (entry) => entry.documentId == document.id,
      );
      final titles = [for (final a in plan!.attachments) a.title];
      final note = AiChatMessage(
        id: _uuid.v4(),
        role: AiChatRole.context,
        text: titles.join(', '),
        contextTitles: titles,
        createdAt: now,
      );
      if (index != -1 && _aiChats[index].isDeleted) {
        final tombstone = _aiChats[index];
        if ((tombstone.deletedAt ?? tombstone.updatedAt).isAfter(
          attachStartedAt,
        )) {
          // The chat was deleted while this attach was generating:
          // attaching must not revive it. (A tombstone from before the
          // attach began is the user starting over, below.)
          return false;
        }
      }
      if (index == -1 || _aiChats[index].isDeleted) {
        // Attaching is a user action: a chat deleted before the attach
        // began starts over empty with the new context, like asking a
        // fresh question does.
        final fresh = DocumentAiChat(
          documentId: document.id,
          messages: [note],
          contextAttachments: plan!.attachments,
          createdAt: now,
          updatedAt: now,
        );
        if (index == -1) {
          _aiChats.add(fresh);
        } else {
          _aiChats[index] = fresh;
        }
      } else {
        final existing = _aiChats[index];
        _aiChats[index] = existing.copyWith(
          messages: [...existing.messages, note],
          contextAttachments: [
            ...existing.contextAttachments,
            ...plan!.attachments,
          ],
          updatedAt: now,
        );
      }
      await _persistAiChats(
        changed: [index == -1 ? _aiChats.last : _aiChats[index]],
      );
      notifyListeners();
      // Re-ask the last question with the new context, in the same job
      // so closing the window keeps the whole flow running.
      final lastQuestion = aiChatForDocument(document.id)?.lastUserMessage;
      if (lastQuestion == null) return true;
      final updatedChat = aiChatForDocument(document.id)!;
      final generators = _aiGenerators(
        config: config,
        token: token,
        client: client,
        localEngine: localEngine,
      );
      final raw = await answerDocumentQuestion(
        document: document,
        summaryText: _freshSummaryText(document),
        attachments: updatedChat.contextAttachments,
        history: updatedChat.messages
            .where((message) => message.id != lastQuestion.id)
            .toList(growable: false),
        question: lastQuestion.text,
        excerpt: lastQuestion.excerpt,
        localeTag: localeTag,
        budgetChars: provider.budgetChars,
        generate: generators.generate,
        generateBatch: generators.generateBatch,
        generateWithPrefix: generators.generateWithPrefix,
        onProgress: onProgress,
        onAttachmentsDropped: (titles) =>
            _aiChatDroppedContext[document.id] = titles,
      );
      final parsed = parseAiChatAnswer(raw);
      if (parsed.text.isEmpty &&
          !parsed.needsContext &&
          !parsed.needsFullDocument) {
        throw const SummaryException(SummaryFailure.emptyResult);
      }
      // A marker-only answer still carries its request: save it with
      // the admission it skipped, so the button has a message to
      // live on instead of a generic error.
      final answerText = parsed.text.isEmpty
          ? (localeTag.startsWith('pt')
                ? 'Não sei a partir do material que recebi.'
                : 'I do not know from the material I received.')
          : parsed.text;
      token.throwIfCancelled();
      // Edited while generating: this answer describes a version
      // that no longer exists. Discard it (the job reports
      // document-changed and offers a retry), like a summary.
      if (!_documentUnchanged(document)) return false;
      return _appendAiChatMessage(
        document.id,
        AiChatMessage(
          id: _uuid.v4(),
          role: AiChatRole.assistant,
          text: answerText,
          needsContext: parsed.needsContext,
          needsFullDocument: parsed.needsFullDocument,
          provider: provider.provider,
          model: provider.model,
          createdAt: _nextMutationTime(),
        ),
      );
    });
    // The plan is known once the job reaches the attach step; wait for
    // the job to settle so the caller can report over-budget titles.
    // The job itself keeps running above the window either way — this
    // only waits, it does not own the work.
    try {
      while (aiChatGeneration.isRunning(document.id)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } finally {
      // Only our own entry: a discarded job lets a newer attach start
      // before this wait ends, and its entry must survive us.
      if (identical(_aiChatAttachInvolved[document.id], involved)) {
        _aiChatAttachInvolved.remove(document.id);
      }
    }
    return plan;
  }

  Future<ReadingVoice?> loadReadingVoice(String id) =>
      _storage.loadReadingVoice(id);

  Future<void> saveReadingVoice(String id, ReadingVoice? voice) =>
      _storage.saveReadingVoice(id, voice);

  /// Saves a settings-sheet [draft] taken from [base], applying only the
  /// fields the user actually changed onto the current settings. A sync
  /// landing while the sheet is open must not be reverted by saving the
  /// stale snapshot whole.
  Future<void> updateSettingsDraft(
    AppSettings draft, {
    required AppSettings base,
  }) async {
    final baseJson = base.toJson();
    final draftJson = draft.toJson();
    final merged = _settings.toJson();
    for (final entry in draftJson.entries) {
      if (entry.key == 'settingsUpdatedAt') continue;
      if (baseJson[entry.key] != entry.value) merged[entry.key] = entry.value;
    }
    await updateSettings(AppSettings.fromJson(merged));
  }

  Future<void> updateSettings(AppSettings settings) async {
    // Stamp the merge clock so this change outranks whatever the server still
    // holds: without it, the next load let a stale server copy overwrite the
    // edit, and appearance settings appeared to reset themselves on upgrade.
    final stamped = settings.copyWith(settingsUpdatedAt: _nextMutationTime());
    if (settings.showLibraryIntro != _settings.showLibraryIntro) {
      _firstLibraryIntro = false;
    }
    _settings = stamped;
    // Persist the sync preferences locally *before* saving, so that turning
    // sync off takes effect immediately (this very save must not be pushed)
    // and a new server address is used from here on.
    await _storage.saveSyncConfig(
      SyncConfig(
        enabled: stamped.syncEnabled,
        serverUrl: stamped.syncServerUrl,
        token: stamped.syncToken,
      ),
    );
    await _storage.saveSettings(stamped);
    if (!BundledReaderFonts.lazy) await loadReaderFont();
    notifyListeners();
  }

  /// Probes a server address on behalf of the settings screen.
  Future<SyncTestResult> testSyncConnection(
    String serverUrl, {
    String token = '',
  }) => _storage.testConnection(serverUrl, token: token);

  /// Stops new uploads before erasing the copy on the previous server.
  Future<bool> turnOffSyncAndClearServer(
    AppSettings settings, {
    AppSettings? base,
  }) async {
    final previous = SyncConfig(
      enabled: _settings.syncEnabled,
      serverUrl: _settings.syncServerUrl,
      token: _settings.syncToken,
    );
    final off = settings.copyWith(syncEnabled: false);
    if (base == null) {
      await updateSettings(off);
    } else {
      await updateSettingsDraft(off, base: base);
      // The draft merge only applies fields that differ from the
      // base: if sync was off in the base but got turned on while
      // the sheet was open, the merge keeps it on — and erasing the
      // server with sync still on would just re-upload everything
      // on the next reconcile. Turning off here is not a draft
      // field; it is the point of the call.
      if (_settings.syncEnabled) {
        await updateSettings(_settings.copyWith(syncEnabled: false));
      }
    }
    return _storage.clearServer(previous);
  }

  /// Timestamp of the last successful exchange with the server, if any.
  Future<DateTime?> lastSyncAt() => _storage.loadLastSyncAt();

  /// Explicit user-triggered "force sync": pulls documents, folders and
  /// settings from the server unconditionally (an empty response is taken
  /// at face value here, unlike the cautious startup load) and merges the
  /// answer with any edit made while the request was in flight. Wired to the
  /// pull-to-refresh gesture on the library screen.
  Future<SyncRunResult> forceSync() {
    final active = _syncInFlight;
    if (active != null) return active;
    final run = _forceSync();
    _syncInFlight = run;
    return run.whenComplete(() {
      if (identical(_syncInFlight, run)) _syncInFlight = null;
    });
  }

  Future<SyncRunResult> _forceSync() async {
    final connection = await _storage.loadSyncConfig();
    if (!connection.enabled) return SyncRunResult.disabled;
    final settingsClockAtStart = _settings.settingsUpdatedAt;
    final result = await _storage.forcePull();
    final current = await _storage.loadSyncConfig();
    if (!current.enabled) return SyncRunResult.disabled;
    if (connection.serverUrl != current.serverUrl ||
        connection.token != current.token) {
      return SyncRunResult.failed;
    }

    // Background sync runs while the library is usable. Merge its answer with
    // the current in-memory state instead of replacing it: an edit made while
    // the GET was in flight must win by its newer timestamp.
    final mergedDocuments = purgeExpiredTombstones(
      mergeById(_documents, result.documents),
    );
    final mergedFolders = purgeExpiredTombstones(
      mergeById(_folders, result.folders),
    );
    final mergedBookmarks = purgeExpiredTombstones(
      mergeById(_bookmarks, result.bookmarks),
    );
    final liveDocumentIds = mergedDocuments
        .where((document) => !document.isDeleted)
        .map((document) => document.id)
        .toSet();
    final now = DateTime.now().toUtc();
    final mergedSummaries = purgeExpiredTombstones(
      mergeById(_summaries, result.summaries).map((summary) {
        // A document deleted on a client from before summaries existed
        // leaves its summary alive on the server. Tombstone orphans here
        // so the text of a deleted document does not linger forever.
        // The stamp outranks the record's own updatedAt: a summary
        // written by a fast clock sits in the future, and plain `now`
        // would lose the next merge and resurrect it.
        if (!summary.isDeleted &&
            !liveDocumentIds.contains(summary.documentId)) {
          final stamp = tombstoneStampAfter(summary, now);
          return summary.copyWith(updatedAt: stamp, deletedAt: stamp);
        }
        return summary;
      }).toList(),
    );
    // StorageService already resolved the local/remote settings clocks. Trust
    // that answer unless the user changed settings after this sync began; in
    // that case updateSettings stamped a different clock and the live draft
    // must win. This also preserves the legacy case where a fresh install
    // adopts remote settings that have no timestamp yet.
    final mergedSettings = _settings.settingsUpdatedAt == settingsClockAtStart
        ? result.settings
        : _settings;

    _documents
      ..clear()
      ..addAll(mergedDocuments);
    _folders
      ..clear()
      ..addAll(mergedFolders);
    _bookmarks
      ..clear()
      ..addAll(mergedBookmarks);
    final mergedAiChats = purgeExpiredTombstones(
      mergeAiChatCollections(_aiChats, result.aiChats).map((chat) {
        // Same orphan rule as summaries: a chat whose document is gone
        // must not keep the conversation alive on the server, stamped
        // above its own updatedAt for the same fast-clock reason.
        if (!chat.isDeleted && !liveDocumentIds.contains(chat.documentId)) {
          final stamp = tombstoneStampAfter(chat, now);
          return chat.copyWith(updatedAt: stamp, deletedAt: stamp);
        }
        return chat;
      }).toList(),
    );
    _summaries
      ..clear()
      ..addAll(mergedSummaries);
    _aiChats
      ..clear()
      ..addAll(mergedAiChats);
    _settings = mergedSettings;
    _visibleDocuments = null;
    _visibleFolders = null;
    _observeMutationTimes();

    // StorageService persisted the network result before returning. If an
    // in-flight local edit changed the merged answer, persist and publish the
    // newer state once more so disk, memory and server converge.
    if (!sameRecordVersions(mergedDocuments, result.documents)) {
      await _storage.saveDocuments(mergedDocuments);
    }
    if (!sameRecordVersions(mergedFolders, result.folders)) {
      await _storage.saveFolders(mergedFolders);
    }
    if (!sameRecordVersions(mergedBookmarks, result.bookmarks)) {
      await _storage.saveBookmarks(mergedBookmarks);
    }
    if (!sameRecordVersions(mergedSummaries, result.summaries)) {
      await _storage.saveSummaries(mergedSummaries);
    }
    // Content comparison, not just revisions: a union merge can gain
    // messages from this device without moving the chat's revision,
    // and that union still has to reach disk and the server.
    if (!sameAiChatCollections(mergedAiChats, result.aiChats)) {
      await _storage.saveAiChats(mergedAiChats);
    }
    if (jsonEncode(mergedSettings.toJson()) !=
        jsonEncode(result.settings.toJson())) {
      await _storage.saveSettings(mergedSettings);
    }
    if (!BundledReaderFonts.lazy) await loadReaderFont();
    notifyListeners();
    return switch (result.syncedCollections) {
      6 => SyncRunResult.done,
      0 => SyncRunResult.failed,
      _ => SyncRunResult.partial,
    };
  }

  @override
  void dispose() {
    voiceDownloads.dispose();
    localModelDownloads.dispose();
    summaryGeneration.dispose();
    aiChatGeneration.dispose();
    super.dispose();
  }

  Future<void> loadReaderFont() async {
    try {
      final family = _settings.readerFont;
      await CustomFonts.ensureLoaded(family);
      await BundledReaderFonts.ensureLoaded(family);
    } catch (error) {
      debugPrint('sepia: could not load selected local font: $error');
    }
  }

  DateTime _nextMutationTime() {
    final now = DateTime.now().toUtc();
    final previous = _mutationClock;
    return _mutationClock = previous != null && !now.isAfter(previous)
        ? previous.add(const Duration(microseconds: 1))
        : now;
  }

  void _observeMutationTimes() {
    for (final record in <SyncableRecord>[
      ..._documents,
      ..._folders,
      ..._bookmarks,
      ..._summaries,
      ..._aiChats,
    ]) {
      if (_mutationClock == null || record.updatedAt.isAfter(_mutationClock!)) {
        _mutationClock = record.updatedAt.toUtc();
      }
    }
    final settingsTime = _settings.settingsUpdatedAt;
    if (settingsTime != null &&
        (_mutationClock == null || settingsTime.isAfter(_mutationClock!))) {
      _mutationClock = settingsTime.toUtc();
    }
  }

  Future<void> _persistDocument(LibraryDocument changed) {
    _visibleDocuments = null;
    return _storage.saveDocument(_documents, changed);
  }

  Future<void> _persistDocuments({List<LibraryDocument>? changed}) {
    _visibleDocuments = null;
    return _storage.saveDocuments(_documents, changed: changed);
  }

  Future<void> _persistFolders() {
    _visibleFolders = null;
    return _storage.saveFolders(_folders);
  }

  Future<void> _persistBookmarks() => _storage.saveBookmarks(_bookmarks);

  Future<void> _persistSummaries() => _storage.saveSummaries(_summaries);

  Future<void> _persistAiChats({List<DocumentAiChat>? changed}) =>
      _storage.saveAiChats(_aiChats, changed: changed);

  Future<void> _persistLibrary() async {
    await Future.wait([_persistDocuments(), _persistFolders()]);
  }

  LibraryFolder _createFolderInMemory({
    required String name,
    String? parentId,
  }) {
    final now = _nextMutationTime();
    final cleanName = _cleanFolderName(name);
    final folder = LibraryFolder(
      id: _uuid.v4(),
      name: _uniqueFolderName(
        cleanName.isEmpty
            ? (_usesEnglish ? 'New folder' : 'Nova pasta')
            : cleanName,
        parentId,
      ),
      parentId: parentId,
      createdAt: now,
      updatedAt: now,
    );
    _folders.add(folder);
    return folder;
  }

  LibraryDocument _createDocumentInMemory({
    required String title,
    required String extension,
    required String content,
    String? folderId,
  }) {
    final now = _nextMutationTime();
    final document = LibraryDocument(
      id: _uuid.v4(),
      title: title.trim().isEmpty
          ? (_usesEnglish ? 'Untitled' : 'Sem título')
          : title.trim(),
      content: content,
      extension: extension,
      folderId: folderId,
      createdAt: now,
      updatedAt: now,
    );
    _documents.add(document);
    return document;
  }

  String _cleanFolderName(String name) => name
      .trim()
      .replaceAll(RegExp(r'[\\/]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');

  String _uniqueFolderName(
    String requested,
    String? parentId, {
    String? exceptId,
  }) {
    final names = live(_folders)
        .where((folder) => folder.parentId == parentId && folder.id != exceptId)
        .map((folder) => folder.name.toLowerCase())
        .toSet();
    if (!names.contains(requested.toLowerCase())) return requested;
    var suffix = 2;
    while (names.contains('$requested $suffix'.toLowerCase())) {
      suffix++;
    }
    return '$requested $suffix';
  }

  bool get _usesEnglish {
    if (_settings.localeCode == 'en') return true;
    if (_settings.localeCode == 'pt_BR') return false;
    return PlatformDispatcher.instance.locale.languageCode == 'en';
  }
}

const _welcomeDocumentPt = '''# Bem-vindo ao Sépia

Um lugar calmo para **ler, escrever e guardar** seus textos.

## Comece por aqui

- Importe arquivos `.md`, `.txt`, `.html` ou arquivos de código.
- Crie um Markdown direto na biblioteca, em qualquer pasta.
- Ajuste fonte, tamanho, entrelinha, largura e cores da leitura.
- Ative o **modo leitura** para esconder as ferramentas e travar a edição.
- Exporte seu texto quando quiser — ele continua sendo seu.

> A melhor interface de leitura é aquela que desaparece quando o texto começa.

## Ouvir em vez de ler

No modo leitura, o botão de fone lê o documento em voz alta.

- Se o texto tem títulos `#` ou `##`, dá para escolher **de qual capítulo começar** — ou continuar de onde você parou.
- A voz padrão é a do próprio Android ou do navegador: não baixa nada e funciona sem internet.
- Em **Configurações → Leitura em voz alta** dá para ajustar a **velocidade**, escolher a voz do sistema ou conectar a uma **API ou servidor TTS**. No Sépia normal, também há modelos neurais opcionais que rodam no aparelho: Supertonic 2/3, Piper e Kokoro. O modo remoto também está disponível na Lite e envia os trechos ao destino escolhido, com autorização explícita.

## Marcadores

Ainda no modo leitura, marque onde você parou e volte depois pela lista de marcadores. A marcação fica presa ao trecho do texto, não a uma posição de rolagem — ela não escorrega quando o documento muda de tamanho.

## Documentos grandes

Textos muito longos são editados **por partes**, seguindo os capítulos do próprio arquivo, para a digitação não travar. O arquivo salvo continua inteiro, e o modo leitura mostra tudo de uma vez.

## O que ele entende

Títulos, **negrito**, *itálico*, ~~riscado~~, listas, tarefas, citações, tabelas, links, imagens, notas de rodapé e código com destaque de sintaxe:

```dart
void main() {
  print('Olá, Sépia!');
}
```

| Atalho | O que faz |
|---|---|
| Puxar a biblioteca para baixo | Sincroniza com o servidor |
| Tocar no título | Renomeia o documento |
| Configurações → Tamanho da interface | Deixa tudo maior ou menor |

Boa leitura. ☕
''';

const _welcomeDocumentEn = '''# Welcome to Sépia

A calm place to **read, write, and keep** your texts.

## Start here

- Import `.md`, `.txt`, `.html`, or source-code files.
- Create a Markdown document straight in the library, in any folder.
- Adjust the font, size, line height, width, and colours for your reading.
- Turn on **reading mode** to hide the tools and lock editing.
- Export your text whenever you want — it remains yours.

> The best reading interface disappears when the text begins.

## Listen instead of reading

In reading mode, the headphone button reads the document out loud.

- If the text has `#` or `##` headings, you can pick **which chapter to start from** — or carry on from where you stopped.
- The default voice is the one Android or your browser already has: nothing to download, and it works offline.
- Under **Settings → Read aloud**, adjust **speed**, choose the system voice, or connect to an **API or TTS server**. Full Sépia also offers optional on-device models: Supertonic 2/3, Piper and Kokoro. Remote speech is also available in Lite and sends passages to your chosen destination with explicit permission.

## Bookmarks

Still in reading mode, mark where you stopped and come back later from the bookmark list. A bookmark is anchored to the passage, not to a scroll position — it does not drift when the document changes size.

## Long documents

Very long texts are edited **in parts**, following the file's own chapters, so typing stays responsive. The saved file remains whole, and reading mode shows all of it at once.

## What it understands

Headings, **bold**, *italic*, ~~strikethrough~~, lists, tasks, quotes, tables, links, images, footnotes, and code with syntax highlighting:

```dart
void main() {
  print('Hello, Sépia!');
}
```

| Shortcut | What it does |
|---|---|
| Pull the library down | Syncs with the server |
| Tap the title | Renames the document |
| Settings → Interface size | Makes everything bigger or smaller |

Enjoy your reading. ☕
''';
