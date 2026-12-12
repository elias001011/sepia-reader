import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/bookmark.dart';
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
  final Uuid _uuid = const Uuid();
  final List<LibraryDocument> _documents = [];
  final List<LibraryFolder> _folders = [];
  final List<ReadingBookmark> _bookmarks = [];
  final List<DocumentSummary> _summaries = [];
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
    final now = _nextMutationTime();
    final ext = extension.replaceFirst('.', '').toLowerCase();
    final suffix = '.$ext';
    var cleanTitle = title.trim();
    if (cleanTitle.toLowerCase().endsWith(suffix)) {
      cleanTitle = cleanTitle.substring(0, cleanTitle.length - suffix.length);
    }
    final document = LibraryDocument(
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
    _documents.add(document);
    await _persistDocument(document);
    notifyListeners();
    return document;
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
    await _persistDocuments();
    if (hadBookmarks) await _persistBookmarks();
    if (hadSummary) await _persistSummaries();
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
    await Future.wait([
      _persistFolders(),
      _persistDocuments(),
      _persistBookmarks(),
      _persistSummaries(),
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
    await Future.wait([
      _persistFolders(),
      _persistDocuments(),
      _persistBookmarks(),
      _persistSummaries(),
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

  /// Stores a freshly generated summary. Returns false without saving when
  /// the document was deleted or edited while generation ran, so a summary
  /// is never attached to a version it did not read.
  Future<bool> saveDocumentSummary({
    required LibraryDocument document,
    required String text,
    required String locale,
    required String provider,
    required String model,
  }) async {
    final current = documentById(document.id);
    if (current == null ||
        documentSummarySourceHash(current) !=
            documentSummarySourceHash(document)) {
      return false;
    }
    final now = _nextMutationTime();
    final existingIndex = _summaries.indexWhere(
      (summary) => summary.documentId == document.id,
    );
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
    if (!_tombstoneSummaries({documentId}, _nextMutationTime())) return;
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

  Future<ReadingVoice?> loadReadingVoice(String id) =>
      _storage.loadReadingVoice(id);

  Future<void> saveReadingVoice(String id, ReadingVoice? voice) =>
      _storage.saveReadingVoice(id, voice);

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
  Future<bool> turnOffSyncAndClearServer(AppSettings settings) async {
    final previous = SyncConfig(
      enabled: _settings.syncEnabled,
      serverUrl: _settings.syncServerUrl,
      token: _settings.syncToken,
    );
    await updateSettings(settings.copyWith(syncEnabled: false));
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
        if (!summary.isDeleted &&
            !liveDocumentIds.contains(summary.documentId)) {
          return summary.copyWith(updatedAt: now, deletedAt: now);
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
    _summaries
      ..clear()
      ..addAll(mergedSummaries);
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
    if (jsonEncode(mergedSettings.toJson()) !=
        jsonEncode(result.settings.toJson())) {
      await _storage.saveSettings(mergedSettings);
    }
    if (!BundledReaderFonts.lazy) await loadReaderFont();
    notifyListeners();
    return switch (result.syncedCollections) {
      5 => SyncRunResult.done,
      0 => SyncRunResult.failed,
      _ => SyncRunResult.partial,
    };
  }

  @override
  void dispose() {
    voiceDownloads.dispose();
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

  Future<void> _persistDocuments() {
    _visibleDocuments = null;
    return _storage.saveDocuments(_documents);
  }

  Future<void> _persistFolders() {
    _visibleFolders = null;
    return _storage.saveFolders(_folders);
  }

  Future<void> _persistBookmarks() => _storage.saveBookmarks(_bookmarks);

  Future<void> _persistSummaries() => _storage.saveSummaries(_summaries);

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
