import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../models/document_drop.dart';
import '../models/library_document.dart';
import '../models/library_folder.dart';
import '../services/document_drop.dart';
import '../services/document_kind.dart';
import '../services/library_index.dart';
import '../services/library_sort.dart';
import '../services/html_preview.dart';
import '../services/document_io.dart';
import '../services/folder_importer.dart';
import '../services/update_checker.dart';
import '../state/app_controller.dart';
import '../theme/sepia_motion.dart';
import '../widgets/name_entry_sheet.dart';
import '../widgets/primary_shortcut.dart';
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';
import '../widgets/summary_batch_card.dart';
import '../widgets/top_bar.dart';
import '../widgets/voice_download_banner.dart';
import 'editor_screen.dart';
import 'folder_destination_sheet.dart';
import 'document_summary_sheet.dart';
import 'summary_batch_sheet.dart';
import 'settings_sheet.dart';

const _libraryMaxWidth = 1180.0;
const _libraryGutter = 16.0;
const _libraryCardGap = 12.0;
const _libraryToolbarHeight = SepiaTopBar.height;

/// Searches multi-megabyte documents without lowercasing and retaining a
/// second copy of the whole library. On native platforms [compute] runs this
/// scan on a worker isolate, so a content query never executes in build/layout.
List<String> _searchDocumentBodies(Map<String, Object> request) {
  final query = request['query']! as String;
  final documents = (request['documents']! as List).cast<List>();
  final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
  return [
    for (final document in documents)
      if (pattern.hasMatch(document[1] as String) ||
          pattern.hasMatch(document[2] as String))
        document[0] as String,
  ];
}

enum _LibraryActionGroup { create, import }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _libraryFocus = FocusNode(debugLabel: 'Library');
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Search library');
  bool _searchOpen = false;
  String _query = '';
  String? _currentFolderId;
  Timer? _searchDebounce;
  Set<String> _searchResultIds = const {};
  int _searchGeneration = 0;
  bool _searchRunning = false;

  /// Signature of the document set the on-screen search results were computed
  /// from. A bare [_refresh] (a favourite toggled, a background sync landing)
  /// must not re-run the whole content search — and blank the results for a
  /// frame — when nothing a query could match has actually changed.
  int? _searchedCorpusSignature;

  bool _openingDocument = false;
  bool _dismissedFirstIntro = false;

  /// Ids picked in multi-select mode. Empty means the screen is in its
  /// normal browsing state; non-empty swaps the top bar for the action bar
  /// and turns a card tap into a select/deselect.
  final Set<String> _selectedDocIds = {};
  final Set<String> _selectedFolderIds = {};
  bool get _selecting =>
      _selectedDocIds.isNotEmpty || _selectedFolderIds.isNotEmpty;

  bool _isImportingFolder = false;
  bool _isImportingFiles = false;
  bool _isDraggingFiles = false;
  late final DocumentDropBinding _documentDropBinding;

  /// Measured height of the pinned floating header, so the scroll view can
  /// leave exactly that much room above its content. Updated whenever the
  /// header's contents change (top bar ⇄ selection bar, a notice appearing).
  double _headerHeight = 0;

  /// Measured height of the floating summary-batch card (0 while no
  /// batch shows), so the grid's bottom padding can grow by that
  /// much and the last row can scroll clear of the card.
  double _batchCardHeight = 0;
  List<LibraryDocument>? _indexedDocuments;
  List<LibraryFolder>? _indexedFolders;
  LibraryIndex? _libraryIndex;

  LibraryIndex _indexFor(
    List<LibraryDocument> documents,
    List<LibraryFolder> folders,
  ) {
    if (!identical(_indexedDocuments, documents) ||
        !identical(_indexedFolders, folders)) {
      _indexedDocuments = documents;
      _indexedFolders = folders;
      _libraryIndex = LibraryIndex(documents, folders);
    }
    return _libraryIndex!;
  }

  /// Scroll position of the library. It is kept when folders change, so
  /// opening a folder does not jump back to the top.
  final _libraryScroll = ScrollController(keepScrollOffset: false);
  final _gridAnchorKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
    _documentDropBinding = bindDocumentDrop(
      onDragActive: _setFileDragActive,
      onDrop: _importDroppedFiles,
    );
    unawaited(_checkForUpdate());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.takeLibraryUnreadableNotice()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.libraryUnreadable),
          duration: const Duration(seconds: 12),
        ),
      );
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _documentDropBinding.dispose();
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    _libraryFocus.dispose();
    _libraryScroll.dispose();
    super.dispose();
  }

  void _refresh() {
    if (_currentFolderId != null &&
        widget.controller.folderById(_currentFolderId!) == null) {
      _currentFolderId = null;
    }
    // Prune ghost selection: entries deleted elsewhere (sync landing,
    // another window) must not keep the selection bar alive with a
    // count of things that no longer exist.
    if (_selectedDocIds.isNotEmpty) {
      final liveIds = {
        for (final document in widget.controller.documents) document.id,
      };
      _selectedDocIds.retainWhere(liveIds.contains);
    }
    if (_selectedFolderIds.isNotEmpty) {
      final liveIds = {
        for (final folder in widget.controller.folders) folder.id,
      };
      _selectedFolderIds.retainWhere(liveIds.contains);
    }
    if (_query.trim().isNotEmpty) {
      final signature = _corpusSignature(widget.controller.documents);
      if (signature != _searchedCorpusSignature) {
        _scheduleSearch(_searchController.text);
      }
    }
    if (mounted) setState(() {});
  }

  /// Cheap fingerprint of the searchable corpus. `updatedAt` moves on every
  /// edit, so id + timestamp catches any change that could alter which
  /// documents a query matches, without hashing the bodies themselves.
  int _corpusSignature(List<LibraryDocument> documents) {
    var hash = documents.length;
    for (final document in documents) {
      hash = Object.hash(hash, document.id, document.updatedAt);
    }
    return hash;
  }

  void _scheduleSearch(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 180),
      () => _runSearch(value),
    );
  }

  void _onSearchChanged(String value) {
    _searchGeneration++;
    _scheduleSearch(value);
  }

  Future<void> _runSearch(String value) async {
    if (!mounted) return;
    final query = value.trim();
    final generation = ++_searchGeneration;
    if (query.isEmpty) {
      setState(() {
        _query = '';
        _searchResultIds = const {};
        _searchRunning = false;
        _searchedCorpusSignature = null;
      });
      return;
    }

    final documents = widget.controller.documents;
    final signature = _corpusSignature(documents);
    setState(() {
      _query = value;
      _searchResultIds = const {};
      _searchRunning = true;
    });
    final result = kIsWeb
        ? await _searchDocumentsCooperatively(documents, query, generation)
        : await compute(_searchDocumentBodies, {
            'query': query,
            'documents': [
              for (final document in documents)
                <String>[
                  document.id,
                  '${document.title}.${document.extension}',
                  document.content,
                ],
            ],
          });
    if (!mounted || generation != _searchGeneration) return;
    setState(() {
      _searchResultIds = result.toSet();
      _searchRunning = false;
      _searchedCorpusSignature = signature;
    });
  }

  /// Flutter Web has no worker isolate behind [compute]. Scan bounded pieces
  /// and yield between them instead, so a large file cannot monopolise the
  /// browser event loop for the whole query. The overlap preserves matches
  /// that cross a chunk boundary.
  Future<List<String>> _searchDocumentsCooperatively(
    List<LibraryDocument> documents,
    String query,
    int generation,
  ) async {
    const chunkSize = 64 * 1024;
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    final overlap = (query.length - 1).clamp(0, chunkSize - 1);
    final matches = <String>[];
    for (final document in documents) {
      if (generation != _searchGeneration) return const [];
      if (pattern.hasMatch('${document.title}.${document.extension}')) {
        matches.add(document.id);
        continue;
      }
      final content = document.content;
      var offset = 0;
      var found = false;
      while (offset < content.length) {
        final end = (offset + chunkSize).clamp(0, content.length);
        if (pattern.hasMatch(content.substring(offset, end))) {
          found = true;
          break;
        }
        if (end == content.length) break;
        offset = end - overlap;
        await Future<void>.delayed(Duration.zero);
        if (generation != _searchGeneration) return const [];
      }
      if (found) matches.add(document.id);
      await Future<void>.delayed(Duration.zero);
    }
    return matches;
  }

  void _openSearch() {
    if (!_searchOpen) setState(() => _searchOpen = true);
    _searchFocus.requestFocus();
  }

  void _leaveSearchField() {
    if (_searchOpen && _searchController.text.trim().isEmpty) {
      _clearSearch();
    } else if (_searchFocus.hasFocus) {
      _libraryFocus.requestFocus();
    }
  }

  void _clearSearch() {
    if (_searchOpen) _libraryFocus.requestFocus();
    _searchDebounce?.cancel();
    _searchGeneration++;
    _searchController.clear();
    _searchedCorpusSignature = null;
    if (_searchOpen || _query.isNotEmpty || _searchRunning) {
      setState(() {
        _searchOpen = false;
        _query = '';
        _searchResultIds = const {};
        _searchRunning = false;
      });
    }
  }

  String _folderPathNames(
    String? folderId,
    Map<String, LibraryFolder> folderById,
  ) {
    final names = <String>[];
    final seen = <String>{};
    var currentId = folderId;
    while (currentId != null && seen.add(currentId)) {
      final folder = folderById[currentId];
      if (folder == null) break;
      names.add(folder.name);
      currentId = folder.parentId;
    }
    return names.reversed.join(' / ');
  }

  /// A newer release, once one has been found. Checked when the library
  /// opens, quietly: a missing connection is not worth interrupting anyone
  /// for, so a failure here leaves the banner simply absent.
  AppUpdate? _update;

  Future<void> _checkForUpdate() async {
    if (!widget.controller.settings.checkForUpdates) return;
    try {
      final update = await widget.controller.updates.check();
      if (mounted && update != null) setState(() => _update = update);
    } catch (error) {
      debugPrint('sepia: update check failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final normalizedQuery = _query.trim().toLowerCase();
    final searching = normalizedQuery.isNotEmpty;
    final settings = widget.controller.settings;
    final showIntro =
        _currentFolderId == null &&
        !searching &&
        !_selecting &&
        (settings.showLibraryIntro ||
            widget.controller.firstLibraryIntro && !_dismissedFirstIntro);
    final allDocuments = widget.controller.documents;
    final allFolders = widget.controller.folders;
    final index = _indexFor(allDocuments, allFolders);
    final sort = LibrarySort.parse(settings.librarySort);
    final sortAscending = settings.librarySortAscending;
    // Sorted copies: the index lists are shared and must not be
    // mutated. Folders stay before documents in the grid; the chosen
    // order applies within each group (see sortLibraryFolders).
    final documents = sortLibraryDocuments(
      searching
          ? allDocuments
                .where((document) => _searchResultIds.contains(document.id))
                .toList(growable: false)
          : index.documentsByFolder[_currentFolderId] ??
                const <LibraryDocument>[],
      sort: sort,
      ascending: sortAscending,
      lastOpened: widget.controller.lastOpened,
    );
    final folders = searching
        ? const <LibraryFolder>[]
        : sortLibraryFolders(
            index.foldersByParent[_currentFolderId] ?? const <LibraryFolder>[],
            sort: sort,
            ascending: sortAscending,
          );
    final folderById = index.folderById;
    final childFolderCounts = index.childFolderCounts;
    final folderDocumentCounts = index.folderDocumentCounts;

    // Before _MeasureSize has reported, use a close estimate so the content
    // does not start flush at the top for one frame and then jump down.
    final headerSpace = _libraryHeaderSpace(context);

    final screen = PopScope(
      canPop: _currentFolderId == null && !_selecting && !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          _clearSelection();
        } else if (_searchOpen) {
          _clearSearch();
        } else if (_currentFolderId != null) {
          _enterFolder(
            widget.controller.folderById(_currentFolderId!)?.parentId,
          );
        }
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              // The floating header handles the top inset itself; SafeArea keeps
              // the library clear of the gesture bar and any side cutout, the
              // way `body: SafeArea(...)` used to before this was pinned.
              // removeTop then zeroes the status-bar inset for descendants, so a
              // nested scroll view (the card grid) does not re-add it as a gap —
              // that regressed the moment the body-level SafeArea went away.
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: SafeArea(
                  top: false,
                  child: RefreshIndicator(
                    // The spinner drops in below the floating header, not under it.
                    edgeOffset: headerSpace,
                    onRefresh: _forceSync,
                    child: CustomScrollView(
                      controller: _libraryScroll,
                      key: PageStorageKey(
                        'library-${widget.controller.settings.libraryLayout}',
                      ),
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        // Reserve the room the pinned header floats in; the library
                        // scrolls under it.
                        SliverToBoxAdapter(
                          child: SizedBox(height: headerSpace),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: _libraryGutter,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: _libraryMaxWidth,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (showIntro) ...[
                                      _libraryIntro(
                                        context,
                                        dismissible: !settings.showLibraryIntro,
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    _sectionHeader(
                                      context,
                                      documentCount: documents.length,
                                      folderCount: folders.length,
                                    ),
                                    const SizedBox(height: 16),
                                    if (_searchRunning)
                                      const LinearProgressIndicator()
                                    else if (documents.isEmpty &&
                                        folders.isEmpty)
                                      _emptyState(context),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Marks where the grid starts, so the section chips can
                        // scroll to the folders or the files.
                        SliverToBoxAdapter(
                          key: _gridAnchorKey,
                          child: const SizedBox.shrink(),
                        ),
                        if (documents.isNotEmpty || folders.isNotEmpty)
                          SliverLayoutBuilder(
                            builder: (context, constraints) {
                              final grid = _libraryGridMetrics(
                                context,
                                constraints.crossAxisExtent,
                              );
                              return SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  grid.side,
                                  0,
                                  grid.side,
                                  // Compensating room for the floating
                                  // batch card: its offset from the
                                  // bottom plus its measured height,
                                  // so the last row scrolls clear of
                                  // it instead of hiding behind it.
                                  _batchCardHeight <= 0
                                      ? 48
                                      : MediaQuery.paddingOf(context).bottom +
                                            (MediaQuery.sizeOf(context).width <
                                                    620
                                                ? 92
                                                : 20) +
                                            _batchCardHeight +
                                            16,
                                ),
                                sliver: SliverGrid(
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: grid.columns,
                                        mainAxisExtent: grid.mainAxisExtent,
                                        crossAxisSpacing: _libraryCardGap,
                                        mainAxisSpacing: _libraryCardGap,
                                      ),
                                  delegate: SliverChildBuilderDelegate(
                                    (context, index) => _libraryCard(
                                      index: index,
                                      folders: folders,
                                      documents: documents,
                                      searching: searching,
                                      folderById: folderById,
                                      folderDocumentCounts:
                                          folderDocumentCounts,
                                      childFolderCounts: childFolderCounts,
                                    ),
                                    childCount:
                                        folders.length + documents.length,
                                  ),
                                ),
                              );
                            },
                          )
                        else
                          SliverToBoxAdapter(
                            child: SizedBox(
                              height:
                                  MediaQuery.sizeOf(context).width < 620 &&
                                      !_selecting
                                  ? 96
                                  : 48,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Pinned above the library, floating over it. The bar you act on
            // stays put and the content slides under it; only the cards below
            // scroll away. `_MeasureSize` feeds the real height back so the
            // spacer sliver above matches whatever is showing right now
            // (top bar vs selection bar, with or without a notice).
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _MeasureSize(
                onChange: (size) {
                  // Fires from a post-frame callback: the State may already be
                  // gone (hot reload, the home widget being swapped out).
                  if (!mounted) return;
                  if ((size.height - _headerHeight).abs() > 0.5) {
                    setState(() => _headerHeight = size.height);
                  }
                },
                child: _floatingHeader(context),
              ),
            ),
            // The batch card floats over the library while summaries
            // generate in the background; on a narrow screen it sits
            // above the FAB instead of covering it.
            Positioned(
              left: _libraryGutter,
              right: _libraryGutter,
              bottom:
                  MediaQuery.paddingOf(context).bottom +
                  (MediaQuery.sizeOf(context).width < 620 ? 92 : 20),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SummaryBatchCard(
                    controller: widget.controller,
                    onHeightChanged: (height) {
                      if (!mounted) return;
                      if ((height - _batchCardHeight).abs() > 0.5) {
                        setState(() => _batchCardHeight = height);
                      }
                    },
                  ),
                ),
              ),
            ),
            if (_isDraggingFiles) _dropOverlay(context),
          ],
        ),
        floatingActionButton:
            MediaQuery.sizeOf(context).width < 620 && !_selecting
            ? FloatingActionButton.extended(
                key: const ValueKey('library-fab'),
                // No hero flight to the document route.
                heroTag: null,
                onPressed: _showLibraryActions,
                icon: const Icon(Icons.add_rounded),
                label: Text(context.l10n.newLabel),
              )
            : const SizedBox.shrink(key: ValueKey('library-fab-hidden')),
      ),
    );
    return _withShortcuts(screen);
  }

  Widget _withShortcuts(Widget child) => CallbackShortcuts(
    bindings: {
      if (!_selecting) ...{
        primaryShortcut(LogicalKeyboardKey.keyF): _openSearch,
        primaryShortcut(LogicalKeyboardKey.keyN): _createDocument,
        primaryShortcut(LogicalKeyboardKey.keyO): _importFiles,
        primaryShortcut(LogicalKeyboardKey.comma): _openSettings,
      },
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (_selecting) {
          _clearSelection();
        } else if (_searchOpen) {
          _clearSearch();
        } else if (_currentFolderId != null) {
          _enterFolder(
            widget.controller.folderById(_currentFolderId!)?.parentId,
          );
        }
      },
    },
    child: Focus(
      focusNode: _libraryFocus,
      autofocus: true,
      skipTraversal: true,
      child: child,
    ),
  );

  Widget _libraryCard({
    required int index,
    required List<LibraryFolder> folders,
    required List<LibraryDocument> documents,
    required bool searching,
    required Map<String, LibraryFolder> folderById,
    required Map<String, int> folderDocumentCounts,
    required Map<String, int> childFolderCounts,
  }) {
    if (index < folders.length) {
      final folder = folders[index];
      if (widget.controller.settings.libraryLayout != 'standard') {
        return _compactEntry(
          title: folder.name,
          subtitle: context.l10n.fileCount(
            folderDocumentCounts[folder.id] ?? 0,
          ),
          icon: Icons.folder_rounded,
          iconColor: Theme.of(context).colorScheme.primary,
          selected: _selectedFolderIds.contains(folder.id),
          onOpen: () => _enterFolder(folder.id),
          onSelect: () => _toggleSelectFolder(folder.id),
          actions: {
            context.l10n.rename: () => _renameFolder(folder),
            context.l10n.moveTo: () => _moveFolder(folder),
            context.l10n.delete: () => _deleteFolder(folder),
          },
        );
      }
      return _FolderCard(
        folder: folder,
        documentCount: folderDocumentCounts[folder.id] ?? 0,
        childFolderCount: childFolderCounts[folder.id] ?? 0,
        selecting: _selecting,
        selected: _selectedFolderIds.contains(folder.id),
        onToggleSelect: () => _toggleSelectFolder(folder.id),
        onOpen: () => _enterFolder(folder.id),
        onRename: () => _renameFolder(folder),
        onMove: () => _moveFolder(folder),
        onDelete: () => _deleteFolder(folder),
      );
    }
    final document = documents[index - folders.length];
    if (widget.controller.settings.libraryLayout != 'standard') {
      return _compactEntry(
        title: '${document.title}.${document.extension}',
        subtitle: searching
            ? _folderPathNames(document.folderId, folderById)
            : document.extension.toUpperCase(),
        icon: document.isFavorite
            ? Icons.star_rounded
            : Icons.description_outlined,
        selected: _selectedDocIds.contains(document.id),
        onOpen: () => _open(document),
        onSelect: () => _toggleSelectDoc(document.id),
        actions: {
          document.isFavorite ? context.l10n.unfavorite : context.l10n.favorite:
              () => widget.controller.toggleFavorite(document.id),
          context.l10n.summaryAction: () => _openSummary(document),
          context.l10n.rename: () => _renameDocument(document),
          context.l10n.moveTo: () => _moveDocument(document),
          context.l10n.exportLabel: () => _export(document),
          context.l10n.delete: () => _confirmDelete(document),
        },
      );
    }
    return _DocumentCard(
      document: document,
      folderPath: searching
          ? _folderPathNames(document.folderId, folderById)
          : null,
      selecting: _selecting,
      selected: _selectedDocIds.contains(document.id),
      onToggleSelect: () => _toggleSelectDoc(document.id),
      onOpen: () => _open(document),
      onFavorite: () => widget.controller.toggleFavorite(document.id),
      onRename: () => _renameDocument(document),
      onMove: () => _moveDocument(document),
      onExport: () => _export(document),
      onSummary: () => _openSummary(document),
      onDelete: () => _confirmDelete(document),
    );
  }

  Widget _compactEntry({
    required String title,
    required String subtitle,
    required IconData icon,
    Color? iconColor,
    required bool selected,
    required VoidCallback onOpen,
    required VoidCallback onSelect,
    required Map<String, VoidCallback> actions,
  }) {
    final grid = widget.controller.settings.libraryLayout == 'grid';
    final scheme = Theme.of(context).colorScheme;
    final trailing = _selecting
        ? const SizedBox(width: 48, height: 48)
        : _EntryMenu(actions: actions);
    final leading = Icon(
      selected && _selecting ? Icons.check_circle : icon,
      key: ValueKey(selected && _selecting),
      color: selected && _selecting ? scheme.primary : iconColor,
    );
    return _AnimatedCard(
      selected: selected,
      child: _EntryHitTarget(
        selecting: _selecting,
        selected: selected,
        onOpen: onOpen,
        onSelect: onSelect,
        secondaryActions: actions,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: grid
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [leading, const Spacer(), trailing]),
                    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                )
              : Row(
                  children: [
                    leading,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    trailing,
                  ],
                ),
        ),
      ),
    );
  }

  void _setFileDragActive(bool active) {
    if (!mounted || !supportsDocumentDrop) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      if (_isDraggingFiles) setState(() => _isDraggingFiles = false);
      return;
    }
    if (_isDraggingFiles != active) {
      setState(() => _isDraggingFiles = active);
    }
  }

  Widget _dropOverlay(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          margin: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: .94),
            border: Border.all(color: scheme.primary, width: 3),
            borderRadius: BorderRadius.circular(28),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.file_download_outlined,
                    size: 58,
                    color: scheme.primary,
                  ),
                  const SizedBox(height: 18),
                  Text(
                    context.l10n.dropFilesHere,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.dropFilesHint,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Everything pinned at the top: the bar (browsing or multi-select), and
  /// any notices under it. Genuinely transparent — only a short fade sits
  /// behind the status bar to keep the clock legible; everywhere else the
  /// library is visible sliding under the floating bars.
  Widget _floatingHeader(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Solid behind the status bar and the bar row so the library does
          // not smear across the clock as it scrolls up; then a short fade,
          // and below that the notices float over the content for real.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topInset + 76,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scheme.surface,
                    scheme.surface,
                    scheme.surface.withValues(alpha: 0),
                  ],
                  stops: const [0, 0.82, 1],
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _toolbar(
                  context,
                  child: _selecting ? _selectionBar(context) : _topBar(context),
                ),
                _currentFolderId == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(
                          _libraryGutter,
                          6,
                          _libraryGutter,
                          0,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: _libraryMaxWidth,
                            ),
                            child: SizedBox(
                              width: double.infinity,
                              child: KeyedSubtree(
                                key: ValueKey('breadcrumbs-$_currentFolderId'),
                                child: _breadcrumbs(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: _libraryMaxWidth,
                    ),
                    child: VoiceDownloadBanner(
                      downloads: widget.controller.voiceDownloads,
                    ),
                  ),
                ),
                if (_update case final update?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: _libraryMaxWidth,
                        ),
                        child: UpdateCard(
                          update: update,
                          onDismiss: () => setState(() => _update = null),
                        ),
                      ),
                    ),
                  ),
                if (_isImportingFolder || _isImportingFiles)
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: _libraryMaxWidth,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: const LinearProgressIndicator(),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(BuildContext context, {required Widget child}) {
    return SepiaTopBar(
      cardKey: const ValueKey('library-toolbar'),
      maxWidth: _libraryMaxWidth,
      highlighted: _selecting,
      child: KeyedSubtree(
        key: ValueKey(_selecting ? 'selection-bar' : 'top-bar'),
        child: child,
      ),
    );
  }

  double _libraryHeaderSpace(BuildContext context) => _headerHeight > 0
      ? _headerHeight
      : MediaQuery.paddingOf(context).top + _libraryToolbarHeight + 20;

  Widget _topBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final wide = MediaQuery.sizeOf(context).width >= 620;
    return Row(
      children: [
        const SizedBox(width: 2),
        DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: SizedBox.square(
            dimension: 34,
            child: Icon(
              Icons.menu_book_rounded,
              color: scheme.onPrimaryContainer,
              size: 21,
            ),
          ),
        ),
        if ((wide &&
                (!_searchOpen || MediaQuery.sizeOf(context).width >= 740)) ||
            !_searchOpen) ...[
          const SizedBox(width: 8),
          Flexible(
            flex: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(
                'Sépia',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
        const SizedBox(width: 8),
        Expanded(
          child: _searchOpen
              ? KeyedSubtree(
                  key: const ValueKey('library-search-open'),
                  child: _searchField(context, compact: !wide),
                )
              : const SizedBox.shrink(key: ValueKey('library-search-closed')),
        ),
        TextFieldTapRegion(
          groupId: _searchFocus,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SepiaTopBarButton(
                tooltip: _searchOpen
                    ? MaterialLocalizations.of(context).closeButtonLabel
                    : l10n.searchHint,
                icon: _searchOpen ? Icons.close_rounded : Icons.search_rounded,
                onPressed: _searchOpen ? _clearSearch : _openSearch,
              ),
              SepiaTopBarButton(
                tooltip: l10n.appearance,
                icon: Icons.settings_rounded,
                onPressed: _openSettings,
              ),
              if (wide) ...[
                const SizedBox(width: 4),
                OutlinedButton.icon(
                  onPressed: () =>
                      _showLibraryActions(group: _LibraryActionGroup.import),
                  icon: const Icon(Icons.upload_file_rounded),
                  label: Text(l10n.importLabel),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () =>
                      _showLibraryActions(group: _LibraryActionGroup.create),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(l10n.newLabel),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _searchField(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Semantics(
      label: l10n.searchHint,
      child: TextField(
        key: const ValueKey('library-search'),
        groupId: _searchFocus,
        controller: _searchController,
        focusNode: _searchFocus,
        onChanged: _onSearchChanged,
        onTapOutside: (_) => _leaveSearchField(),
        textInputAction: TextInputAction.search,
        onSubmitted: (value) {
          if (value.trim().isEmpty) {
            _clearSearch();
            return;
          }
          _searchDebounce?.cancel();
          unawaited(_runSearch(value));
        },
        style: theme.textTheme.bodyMedium,
        decoration: InputDecoration(
          isDense: true,
          hintText: compact ? l10n.librarySearch : l10n.searchHint,
          hintMaxLines: 1,
          filled: true,
          fillColor: theme.colorScheme.surfaceContainerHighest,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: theme.colorScheme.primary),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 9,
          ),
          prefixIcon: const Icon(Icons.search_rounded, size: 18),
          prefixIconConstraints: const BoxConstraints(minWidth: 30),
        ),
      ),
    );
  }

  Widget _libraryIntro(BuildContext context, {required bool dismissible}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isAmoled =
        widget.controller.settings.amoledTheme &&
        theme.brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isAmoled
            ? Colors.black
            : scheme.primaryContainer.withValues(alpha: .55),
        border: isAmoled ? Border.all(color: scheme.outlineVariant) : null,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.libraryHero,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  context.l10n.libraryHeroDescription,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          if (dismissible)
            IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonLabel,
              onPressed: () => setState(() => _dismissedFirstIntro = true),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    );
  }

  Widget _breadcrumbs(BuildContext context) {
    final path = widget.controller.folderPath(_currentFolderId);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ActionChip(
            avatar: const Icon(Icons.home_rounded, size: 18),
            label: Text(context.l10n.root),
            onPressed: _selecting ? null : () => _enterFolder(null),
          ),
          for (final folder in path) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Icon(Icons.chevron_right_rounded, size: 20),
            ),
            ActionChip(
              avatar: const Icon(Icons.folder_rounded, size: 18),
              label: Text(folder.name),
              onPressed: _selecting ? null : () => _enterFolder(folder.id),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionHeader(
    BuildContext context, {
    required int documentCount,
    required int folderCount,
  }) => Wrap(
    spacing: 10,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        _query.isEmpty ? context.l10n.libraryTitle : context.l10n.results,
        style: Theme.of(context).textTheme.headlineSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      Builder(
        builder: (context) => IconButton(
          tooltip: context.l10n.libraryLayout,
          icon: Icon(switch (widget.controller.settings.libraryLayout) {
            'grid' => Icons.grid_view_rounded,
            'list' => Icons.view_list_rounded,
            _ => Icons.view_agenda_outlined,
          }),
          onPressed: () async {
            final layout = await showSheetChoices<String>(
              context: context,
              title: context.l10n.libraryLayout,
              value: widget.controller.settings.libraryLayout,
              choices: [
                SheetChoice(
                  value: 'standard',
                  label: context.l10n.layoutStandard,
                  icon: Icons.view_agenda_outlined,
                ),
                SheetChoice(
                  value: 'grid',
                  label: context.l10n.layoutGrid,
                  icon: Icons.grid_view_rounded,
                ),
                SheetChoice(
                  value: 'list',
                  label: context.l10n.layoutList,
                  icon: Icons.view_list_rounded,
                ),
              ],
            );
            if (layout == null) return;
            await widget.controller.updateSettings(
              widget.controller.settings.copyWith(libraryLayout: layout),
            );
          },
        ),
      ),
      IconButton(
        tooltip: context.l10n.librarySort,
        icon: const Icon(Icons.sort_rounded),
        onPressed: _showSortSheet,
      ),
      // One row that scrolls sideways when it does not fit, like the breadcrumbs.
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ActionChip(
              label: Text(context.l10n.fileCount(documentCount)),
              onPressed: () =>
                  _scrollToSection(files: true, folderCount: folderCount),
            ),
            if (_query.isEmpty) ...[
              const SizedBox(width: 8),
              ActionChip(
                label: Text(context.l10n.folderCount(folderCount)),
                onPressed: () =>
                    _scrollToSection(files: false, folderCount: folderCount),
              ),
            ],
          ],
        ),
      ),
    ],
  );

  /// Ordering choices in the shared sheet pattern. Picking a field
  /// applies at once (in that field's natural direction) and keeps
  /// the sheet open, so the direction below can still be flipped
  /// without reopening; the library behind reorders live.
  Future<void> _showSortSheet() async {
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) {
        var sort = LibrarySort.parse(widget.controller.settings.librarySort);
        var ascending = widget.controller.settings.librarySortAscending;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final l10n = context.l10n;
            Future<void> apply(LibrarySort next, bool nextAscending) async {
              setSheetState(() {
                sort = next;
                ascending = nextAscending;
              });
              await widget.controller.updateSettings(
                widget.controller.settings.copyWith(
                  librarySort: next.name,
                  librarySortAscending: nextAscending,
                ),
              );
            }

            final choices = <(LibrarySort, String, IconData)>[
              (LibrarySort.recent, l10n.sortRecent, Icons.history_rounded),
              (LibrarySort.name, l10n.sortName, Icons.sort_by_alpha_rounded),
              (
                LibrarySort.created,
                l10n.sortCreated,
                Icons.calendar_month_outlined,
              ),
              (LibrarySort.edited, l10n.sortEdited, Icons.edit_outlined),
              (LibrarySort.opened, l10n.sortOpened, Icons.menu_book_outlined),
              (LibrarySort.size, l10n.sortSize, Icons.data_usage_rounded),
              (LibrarySort.type, l10n.sortType, Icons.description_outlined),
            ];
            return SheetScaffold(
              title: l10n.librarySort,
              children: [
                for (final (value, label, icon) in choices)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(icon),
                    title: Text(label),
                    trailing: value == sort
                        ? const Icon(Icons.check_rounded)
                        : null,
                    selected: value == sort,
                    // Picking a new field applies its natural
                    // direction; re-tapping the current field flips
                    // the direction instead of resetting it to
                    // natural under the user.
                    onTap: () => apply(
                      value,
                      value == sort ? !ascending : value.naturalAscending,
                    ),
                  ),
                const Divider(),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: Text(l10n.sortAscending),
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
                    ButtonSegment(
                      value: false,
                      label: Text(l10n.sortDescending),
                      icon: const Icon(Icons.arrow_downward_rounded),
                    ),
                  ],
                  selected: {ascending},
                  onSelectionChanged: (value) => apply(sort, value.first),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _enterFolder(String? folderId) {
    _clearSearch();
    setState(() {
      _currentFolderId = folderId;
      if (folderId != null) _dismissedFirstIntro = true;
      _selectedDocIds.clear();
      _selectedFolderIds.clear();
    });
  }

  /// Side gutter, column count and card height of the library grid for a
  /// viewport of [width]. The grid and [_scrollToSection] both use it.
  ({double side, int columns, double mainAxisExtent}) _libraryGridMetrics(
    BuildContext context,
    double width,
  ) {
    final side = width > _libraryMaxWidth + 2 * _libraryGutter
        ? (width - _libraryMaxWidth) / 2
        : _libraryGutter;
    final contentWidth = width - side * 2;
    final layout = widget.controller.settings.libraryLayout;
    final columns = layout == 'list'
        ? 1
        : layout == 'grid'
        ? (contentWidth / 180).floor().clamp(2, 8)
        : contentWidth >= 980
        ? 3
        : contentWidth >= 620
        ? 2
        : 1;
    final textScaler = MediaQuery.textScalerOf(context);
    final mainAxisExtent = layout == 'list'
        ? math.max(60.0, 22 + textScaler.scale(40))
        : layout == 'grid'
        ? 62 + textScaler.scale(60)
        : 224 +
              (textScaler.scale(160) - 160)
                  .clamp(0.0, double.infinity)
                  .toDouble();
    return (side: side, columns: columns, mainAxisExtent: mainAxisExtent);
  }

  /// Scrolls to the folders (first in the grid) or to the files after them.
  void _scrollToSection({required bool files, required int folderCount}) {
    final anchor = _gridAnchorKey.currentContext?.findRenderObject();
    if (anchor is! RenderSliver || !_libraryScroll.hasClients) return;
    final gridTop = RenderAbstractViewport.of(anchor)
        .getOffsetToReveal(anchor, 0)
        .offset;
    final grid = _libraryGridMetrics(
      context,
      anchor.constraints.crossAxisExtent,
    );
    // Folders and files share the grid: the first file can share a row with the
    // last folders, so the files start in the row that holds them.
    final rows = folderCount ~/ grid.columns;
    final sectionTop = files
        ? gridTop + rows * (grid.mainAxisExtent + _libraryCardGap)
        : gridTop;
    // Leave room for the floating header, as the spacer above the grid does.
    final headerSpace = _libraryHeaderSpace(context);
    final target = (sectionTop - headerSpace).clamp(
      0.0,
      _libraryScroll.position.maxScrollExtent,
    );
    if (context.reducedMotion) {
      _libraryScroll.jumpTo(target);
    } else {
      unawaited(
        _libraryScroll.animateTo(
          target,
          duration: SepiaMotion.slow,
          curve: SepiaMotion.emphasizedCurve,
        ),
      );
    }
  }

  void _clearSelection() => setState(() {
    _selectedDocIds.clear();
    _selectedFolderIds.clear();
  });

  void _toggleSelectDoc(String id) => setState(() {
    _selectedDocIds.contains(id)
        ? _selectedDocIds.remove(id)
        : _selectedDocIds.add(id);
  });

  void _toggleSelectFolder(String id) => setState(() {
    _selectedFolderIds.contains(id)
        ? _selectedFolderIds.remove(id)
        : _selectedFolderIds.add(id);
  });

  /// Contextual bar shown in place of [_topBar] while items are selected:
  /// count on the left, the actions that apply to a mixed selection on the
  /// right.
  Widget _selectionBar(BuildContext context) {
    final count = _selectedDocIds.length + _selectedFolderIds.length;
    // Only needs to know whether *anything* would be exported. A picked
    // document answers it outright; otherwise ask each picked folder in turn
    // and stop at the first that holds something — cheaper than expanding the
    // whole selection into a document list on every selection toggle.
    final hasDocuments =
        _selectedDocIds.isNotEmpty ||
        _selectedFolderIds.any(
          (id) => widget.controller.folderDocumentCount(id) > 0,
        );
    final l10n = context.l10n;
    return Row(
      children: [
        SepiaTopBarButton(
          tooltip: l10n.clearSelection,
          onPressed: _clearSelection,
          icon: Icons.close_rounded,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            l10n.selectionCount(count),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        SepiaTopBarButton(
          tooltip: l10n.moveSelection,
          onPressed: _moveSelection,
          icon: Icons.drive_file_move_outline,
        ),
        if (hasDocuments)
          SepiaTopBarButton(
            tooltip: l10n.summaryBatchAction,
            onPressed: _summarizeSelection,
            icon: Icons.auto_awesome_rounded,
          ),
        if (hasDocuments)
          SepiaTopBarButton(
            tooltip: l10n.exportLabel,
            onPressed: _exportSelection,
            icon: Icons.download_rounded,
          ),
        SepiaTopBarButton(
          tooltip: l10n.delete,
          onPressed: _deleteSelection,
          icon: Icons.delete_outline_rounded,
        ),
      ],
    );
  }

  /// Asks for a destination folder. Returns a `(folderId: …)` record —
  /// `folderId` null meaning the library root — or null if dismissed.
  /// [blockedFolderIds] are hidden from the list: a folder cannot be moved
  /// into itself or one of its descendants. The current folder is marked
  /// when moving a single item.
  Future<({String? folderId})?> _pickFolderDestination({
    required Set<String> blockedFolderIds,
    String? title,
    ({String? id})? currentFolderId,
  }) {
    return showAppSheet<({String? folderId})>(
      context: context,
      builder: (context) => FolderDestinationSheet(
        title: title ?? context.l10n.moveTo,
        currentFolder: currentFolderId,
        folders: [
          for (final folder in widget.controller.folders)
            if (!blockedFolderIds.contains(folder.id)) folder,
        ],
      ),
    );
  }

  Future<bool> _runMutation(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.saveFailed)));
      }
      return false;
    }
  }

  Future<void> _moveSelection() async {
    final folderIds = _selectedFolderIds.toSet();
    final documentIds = _selectedDocIds.toSet();
    final blocked = {
      for (final id in folderIds)
        ...widget.controller.folderContents(id).folderIds,
    };
    final target = await _pickFolderDestination(
      blockedFolderIds: blocked,
      title: context.l10n.moveSelection,
    );
    if (target == null || !mounted) return;
    final ok = await _runMutation(
      () => widget.controller.moveEntries(
        folderIds: folderIds,
        documentIds: documentIds,
        destinationParentId: target.folderId,
      ),
    );
    if (!mounted || !ok) return;
    _clearSelection();
  }

  Future<void> _moveFolder(LibraryFolder folder) async {
    final blocked = widget.controller.folderContents(folder.id).folderIds;
    final target = await _pickFolderDestination(
      blockedFolderIds: blocked,
      currentFolderId: (id: folder.parentId),
    );
    if (target == null || !mounted) return;
    await _runMutation(
      () => widget.controller.moveFolder(folder.id, target.folderId),
    );
  }

  Future<void> _deleteSelection() async {
    final documents = widget.controller
        .documentsForSelection(
          folderIds: _selectedFolderIds,
          documentIds: _selectedDocIds,
        )
        .length;
    // Count every folder that will actually be tombstoned — the picked ones
    // and all their descendants — so the confirmation does not say "1 folder"
    // for a delete that takes a whole subtree, the way the single-folder
    // delete already does.
    final removedFolders = {
      for (final id in _selectedFolderIds)
        ...widget.controller.folderContents(id).folderIds,
    };
    final folders = removedFolders.length;
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.deleteSelectionTitle,
      message: context.l10n.deleteSelectionBody(documents, folders),
      confirmLabel: context.l10n.delete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    // If the folder currently open is one of the doomed ones, step up to its
    // parent — the same place the single-folder delete lands — rather than
    // all the way back to the root.
    final fallbackFolderId =
        _currentFolderId != null && removedFolders.contains(_currentFolderId)
        ? widget.controller.folderById(_currentFolderId!)?.parentId
        : _currentFolderId;
    final ok = await _runMutation(
      () => widget.controller.deleteEntries(
        folderIds: _selectedFolderIds.toSet(),
        documentIds: _selectedDocIds.toSet(),
      ),
    );
    if (!mounted || !ok) return;
    _clearSelection();
    if (fallbackFolderId != _currentFolderId) {
      setState(() => _currentFolderId = fallbackFolderId);
    }
  }

  /// Opens the batch confirmation for the selection, folders expanded
  /// to their whole subtree — the same expansion the export uses, so
  /// the confirmation's total is the real one. The selection clears
  /// only once a batch actually starts.
  void _summarizeSelection() {
    final documents = widget.controller.documentsForSelection(
      folderIds: _selectedFolderIds,
      documentIds: _selectedDocIds,
    );
    showAppSheet<void>(
      context: context,
      builder: (_) => SummaryBatchSheet(
        controller: widget.controller,
        documents: documents,
        onBatchStarted: () {
          if (mounted) _clearSelection();
        },
      ),
    );
  }

  Future<void> _exportSelection() async {
    final documents = widget.controller.documentsForSelection(
      folderIds: _selectedFolderIds,
      documentIds: _selectedDocIds,
    );
    var exported = 0;
    var failed = 0;
    for (final document in documents) {
      try {
        if (await exportDocument(document) == ExportOutcome.saved) exported++;
      } catch (error) {
        failed++;
        debugPrint('sepia: export of ${document.title} failed: $error');
      }
    }
    if (!mounted) return;
    _clearSelection();
    // "Nothing to export" is the wrong thing to say when there was plenty to
    // export and every write threw — the export button is only shown when the
    // selection holds documents.
    final message = exported == 0 && failed > 0
        ? context.l10n.exportSelectionFailed
        : context.l10n.exportedCount(exported);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showLibraryActions({_LibraryActionGroup? group}) async {
    _leaveSearchField();
    final action = await showSheetChoices<Future<void> Function()>(
      context: context,
      title: group == _LibraryActionGroup.import
          ? context.l10n.importLabel
          : context.l10n.newLabel,
      choices: [
        if (group != _LibraryActionGroup.import) ...[
          SheetChoice(
            value: _createDocument,
            label: context.l10n.newDocument,
            icon: Icons.note_add_outlined,
          ),
          SheetChoice(
            value: _createFolder,
            label: context.l10n.newFolder,
            icon: Icons.create_new_folder_outlined,
          ),
        ],
        if (group != _LibraryActionGroup.create) ...[
          SheetChoice(
            value: _importFiles,
            label: context.l10n.importFiles,
            icon: Icons.description_outlined,
          ),
          SheetChoice(
            value: _importFolder,
            label: context.l10n.importFolder,
            subtitle: context.l10n.compatibleFilesOnly,
            icon: Icons.drive_folder_upload_outlined,
          ),
        ],
      ],
    );
    if (mounted && action != null) await action();
  }

  Future<void> _createFolder() async {
    final folderParentId = _currentFolderId;
    final entry = await showAppSheet<NameEntry>(
      context: context,
      builder: (sheetContext) => NameEntrySheet(
        title: sheetContext.l10n.newFolder,
        label: sheetContext.l10n.folderName,
        hint: sheetContext.l10n.folderNameHint,
        actionLabel: sheetContext.l10n.create,
      ),
    );
    if (entry == null || !mounted) return;
    await _runMutation(
      () => widget.controller.createFolder(
        name: entry.name,
        parentId: folderParentId,
      ),
    );
  }

  Future<void> _renameFolder(LibraryFolder folder) async {
    final entry = await showAppSheet<NameEntry>(
      context: context,
      builder: (sheetContext) => NameEntrySheet(
        title: sheetContext.l10n.renameFolder,
        label: sheetContext.l10n.folderName,
        actionLabel: sheetContext.l10n.rename,
        initialValue: folder.name,
      ),
    );
    if (entry == null || !mounted) return;
    await _runMutation(
      () => widget.controller.renameFolder(folder.id, entry.name),
    );
  }

  Future<void> _renameDocument(LibraryDocument document) async {
    final entry = await showAppSheet<NameEntry>(
      context: context,
      builder: (sheetContext) => NameEntrySheet(
        title: sheetContext.l10n.renameDocument,
        label: sheetContext.l10n.fileName,
        actionLabel: sheetContext.l10n.rename,
        initialValue: document.title,
        suffix: '.${document.extension}',
      ),
    );
    if (entry == null || !mounted) return;
    await _runMutation(
      () => widget.controller.renameDocument(document.id, entry.name),
    );
  }

  /// Pull-to-refresh. Reports the outcome, because a spinner that just
  /// stops looks identical whether the server answered, timed out, or was
  /// never contacted at all.
  Future<void> _forceSync() async {
    final result = await widget.controller.forceSync();
    if (!mounted) return;
    final message = switch (result) {
      SyncRunResult.done => context.l10n.syncPullDone,
      SyncRunResult.partial => context.l10n.syncPullPartial,
      SyncRunResult.failed => context.l10n.syncPullFailed,
      SyncRunResult.disabled => context.l10n.syncPullDisabled,
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Deleting a folder used to be refused outright while anything was
  /// inside it, which just made the user empty it by hand first. Warn about
  /// what goes with it, then do the whole thing.
  Future<void> _deleteFolder(LibraryFolder folder) async {
    final contents = widget.controller.folderContents(folder.id);
    final subfolders = contents.folderIds.length - 1;
    final documents = contents.documents.length;
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.deleteFolderTitle(folder.name),
      message: documents == 0 && subfolders == 0
          ? context.l10n.deleteFolderEmptyBody
          : context.l10n.deleteFolderBody(documents, subfolders),
      confirmLabel: context.l10n.delete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final ok = await _runMutation(
      () => widget.controller.deleteFolder(folder.id),
    );
    if (!mounted || !ok) return;
    if (_currentFolderId != null &&
        contents.folderIds.contains(_currentFolderId)) {
      setState(() => _currentFolderId = folder.parentId);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.folderDeleted(folder.name))),
    );
  }

  Future<void> _moveDocument(LibraryDocument document) async {
    final target = await _pickFolderDestination(
      blockedFolderIds: const {},
      title: context.l10n.moveDocument,
      currentFolderId: (id: document.folderId),
    );
    if (target == null || !mounted) return;
    await _runMutation(
      () => widget.controller.moveDocument(document.id, target.folderId),
    );
  }

  Widget _emptyState(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 72, horizontal: 24),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      children: [
        Icon(
          _query.isEmpty
              ? Icons.library_books_outlined
              : Icons.search_off_rounded,
          size: 52,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 16),
        Text(
          _query.isEmpty ? context.l10n.nextReading : context.l10n.nothingFound,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          _query.isEmpty
              ? context.l10n.emptyLibraryHelp
              : context.l10n.emptySearchHelp,
        ),
      ],
    ),
  );

  Future<void> _open(LibraryDocument document) async {
    if (_openingDocument ||
        widget.controller.documentById(document.id) == null) {
      return;
    }
    _leaveSearchField();
    _openingDocument = true;
    _dismissedFirstIntro = true;
    widget.controller.markDocumentOpened(document.id);
    // Do not rebuild the hidden library for every editor autosave.
    widget.controller.removeListener(_refresh);
    try {
      // The system's own page transition (and predictive back on
      // Android): the 3.0 fade-and-rise read worse than the platform
      // animation it replaced, so opening a document is a plain
      // Material route again.
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => EditorScreen(
            controller: widget.controller,
            documentId: document.id,
          ),
        ),
      );
    } finally {
      _openingDocument = false;
      if (mounted) {
        widget.controller.addListener(_refresh);
        _refresh();
      }
    }
  }

  Future<void> _createDocument() async {
    _leaveSearchField();
    final folderId = _currentFolderId;
    final entry = await showAppSheet<NameEntry>(
      context: context,
      builder: (sheetContext) => NameEntrySheet(
        title: sheetContext.l10n.newDocument,
        label: sheetContext.l10n.fileName,
        hint: sheetContext.l10n.fileNameHint,
        actionLabel: sheetContext.l10n.create,
        initialFormat: 'md',
        formats: [
          SheetChoice(value: 'md', label: sheetContext.l10n.markdownFormat),
          SheetChoice(value: 'txt', label: sheetContext.l10n.plainTextFormat),
        ],
      ),
    );
    if (entry == null || !mounted) return;
    // Creating a document is the one place where an empty name has nothing to
    // fall back to, so a blank field opens an empty document instead of an
    // invalid one.
    try {
      final document = await widget.controller.createDocument(
        title: entry.name,
        extension: entry.format ?? 'md',
        folderId: folderId,
      );
      if (mounted) await _open(document);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.saveFailed)));
      }
    }
  }

  Future<void> _importFiles() async {
    if (_isImportingFiles) return;
    _leaveSearchField();
    setState(() => _isImportingFiles = true);
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: context.l10n.importLabel,
        type: FileType.custom,
        allowedExtensions: supportedDocumentExtensions.toList(),
      );
      final selected = <DroppedDocumentFile>[];
      var skipped = 0;
      var totalBytes = 0;
      for (final file in files) {
        // One unreadable file skips and counts; it used to abort
        // the whole pick. The batch caps bound the total however
        // many files were picked.
        try {
          final length = await file.length() ?? maxImportedFileBytes + 1;
          if (length > maxImportedFileBytes ||
              !isSupportedDocumentPath(file.name) ||
              selected.length >= maxImportedFiles ||
              totalBytes + length > maxImportedTotalBytes) {
            skipped++;
            continue;
          }
          final bytes = await file.readAsBytes();
          totalBytes += bytes.length;
          selected.add(DroppedDocumentFile(name: file.name, bytes: bytes));
        } catch (_) {
          skipped++;
        }
      }
      if (mounted && files.isNotEmpty) {
        final result = await _importDocumentFiles(selected);
        if (mounted) {
          _showImportResult(
            result.imported,
            skipped + result.overflow,
            binary: result.binary,
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.importFailed('$error'))),
        );
      }
    } finally {
      if (mounted) setState(() => _isImportingFiles = false);
    }
  }

  Future<void> _importDroppedFiles(DocumentDropSelection selection) async {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        _isImportingFiles) {
      return;
    }
    if (selection.files.isEmpty && selection.skippedFiles == 0) return;
    setState(() {
      _isDraggingFiles = false;
      _isImportingFiles = true;
    });
    try {
      final result = await _importDocumentFiles(selection.files);
      if (mounted) {
        _showImportResult(
          result.imported,
          selection.skippedFiles + result.overflow,
          binary: result.binary,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.importFailed('$error'))),
        );
      }
    } finally {
      if (mounted) setState(() => _isImportingFiles = false);
    }
  }

  Future<({int imported, int binary, int overflow})> _importDocumentFiles(
    List<DroppedDocumentFile> files,
  ) async {
    final accepted = <({String title, String extension, String content})>[];
    var binary = 0;
    for (final file in files) {
      // The extension allowlist is not enough on its own: a picker filter is
      // only a hint the user can override, Android content URIs do not
      // always carry a usable name, and renaming a .docx to .txt walks
      // straight past it. One of those landing in the library used to
      // produce a document full of replacement characters that also broke
      // the reader.
      if (isBinaryPayload(file.bytes)) {
        binary++;
        continue;
      }
      final parts = file.name.split('.');
      final extension = parts.length > 1
          ? parts.removeLast().toLowerCase()
          : 'txt';
      final title = parts.isEmpty ? file.name : parts.join('.');
      accepted.add((
        title: title,
        extension: extension,
        content: decodeImportedText(file.bytes),
      ));
    }
    // One batch: a single library write/push/notify for the whole pick,
    // however many files it held.
    final imported = await widget.controller.importDocuments(
      accepted,
      folderId: _currentFolderId,
    );
    return (
      imported: imported,
      binary: binary,
      overflow: accepted.length - imported,
    );
  }

  void _showImportResult(int imported, int skipped, {int binary = 0}) {
    skipped += binary;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          imported == 0 && binary > 0
              ? context.l10n.unsupportedBinaryFiles(binary)
              : imported == 0
              ? context.l10n.noCompatibleFiles
              : skipped == 0
              ? context.l10n.importedCount(imported)
              : context.l10n.filesImported(imported, skipped),
        ),
      ),
    );
  }

  Future<void> _importFolder() async {
    if (_isImportingFolder) return;
    setState(() => _isImportingFolder = true);
    try {
      final selection = await pickDocumentFolder();
      if (selection == null || !mounted) return;
      final result = await widget.controller.importFolder(
        selection,
        parentId: _currentFolderId,
      );
      if (!mounted) return;
      final skipped = selection.skippedFiles + result.rejected;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.imported == 0
                ? context.l10n.noCompatibleFiles
                : context.l10n.folderImported(result.imported, skipped),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.importFailed('$error'))),
        );
      }
    } finally {
      if (mounted) setState(() => _isImportingFolder = false);
    }
  }

  Future<void> _export(LibraryDocument document) async {
    try {
      final outcome = await exportDocument(document);
      if (mounted && outcome == ExportOutcome.saved) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.exported)));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.exportFailed('$error'))),
        );
      }
    }
  }

  void _openSummary(LibraryDocument document) {
    showAppSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => DocumentSummarySheet(
        controller: widget.controller,
        documentId: document.id,
      ),
    );
  }

  Future<void> _confirmDelete(LibraryDocument document) async {
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.deleteFileQuestion,
      message: context.l10n.deleteFileDescription(
        '${document.title}.${document.extension}',
      ),
      confirmLabel: context.l10n.delete,
      destructive: true,
    );
    if (confirmed && mounted) {
      await _runMutation(() => widget.controller.deleteDocument(document.id));
    }
  }

  void _openSettings() {
    _leaveSearchField();
    showAppSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => SettingsSheet(controller: widget.controller),
    );
  }
}

/// A library card whose selected state (fill + border) animates instead
/// of swapping dry. Still a [Card], with the theme's radius and resting
/// border; only the selection emphasis moves.
class _AnimatedCard extends StatelessWidget {
  const _AnimatedCard({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1 : 0),
      duration: context.motionDuration(SepiaMotion.standard),
      curve: SepiaMotion.curve,
      child: child,
      builder: (context, value, child) => Card(
        clipBehavior: Clip.antiAlias,
        color: Color.lerp(
          scheme.surfaceContainerLow,
          scheme.secondaryContainer,
          value,
        ),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: Color.lerp(
              scheme.outlineVariant.withValues(alpha: .55),
              scheme.primary,
              value,
            )!,
            width: 1 + value,
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: child,
      ),
    );
  }
}

/// Identical action order, icon spacing and hit targets in every layout.
class _EntryMenu extends StatelessWidget {
  const _EntryMenu({required this.actions});
  final Map<String, VoidCallback> actions;
  @override
  Widget build(BuildContext context) {
    final icons = {
      context.l10n.rename: Icons.edit_outlined,
      context.l10n.moveTo: Icons.drive_file_move_outline,
      context.l10n.exportLabel: Icons.download_rounded,
      context.l10n.delete: Icons.delete_outline_rounded,
      context.l10n.favorite: Icons.star_border_rounded,
      context.l10n.summaryAction: Icons.auto_awesome_rounded,
      context.l10n.unfavorite: Icons.star_rounded,
    };
    return IconButton(
      tooltip: MaterialLocalizations.of(context).showMenuTooltip,
      icon: const Icon(Icons.more_vert),
      onPressed: () async {
        final labels = actions.keys.toList(growable: false);
        final picked = await showSheetChoices<String>(
          context: context,
          title: context.l10n.actionsLabel,
          choices: [
            for (final label in labels)
              SheetChoice(label: label, value: label, icon: icons[label]),
          ],
        );
        // The sheet has closed by the time its future completes, so the action
        // always runs against the library, never behind an open panel.
        if (picked == null) return;
        actions[picked]?.call();
      },
    );
  }
}

class _EntryHitTarget extends StatelessWidget {
  const _EntryHitTarget({
    required this.selecting,
    required this.selected,
    required this.onOpen,
    required this.onSelect,
    required this.child,
    this.secondaryActions,
  });

  final bool selecting;
  final bool selected;
  final VoidCallback onOpen;
  final VoidCallback onSelect;
  final Widget child;
  final Map<String, VoidCallback>? secondaryActions;

  Future<void> _openContextMenu(
    BuildContext context,
    TapUpDetails details,
  ) async {
    final actions = secondaryActions;
    if (selecting || actions == null || actions.isEmpty) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final position = RelativeRect.fromRect(
      details.globalPosition & const Size(1, 1),
      Offset.zero & overlay.size,
    );
    final picked = await showMenu<String>(
      context: context,
      position: position,
      items: [
        for (final label in actions.keys)
          PopupMenuItem<String>(value: label, child: Text(label)),
      ],
    );
    if (picked != null) actions[picked]?.call();
  }

  @override
  Widget build(BuildContext context) {
    final target = InkWell(
      onTap: selecting ? onSelect : onOpen,
      onLongPress: onSelect,
      onSecondaryTapUp: secondaryActions == null
          ? null
          : (details) => unawaited(_openContextMenu(context, details)),
      child: child,
    );
    if (!selecting) return target;
    return MergeSemantics(
      child: Semantics(checked: selected, child: target),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({
    required this.folder,
    required this.documentCount,
    required this.childFolderCount,
    required this.selecting,
    required this.selected,
    required this.onToggleSelect,
    required this.onOpen,
    required this.onRename,
    required this.onMove,
    required this.onDelete,
  });

  final LibraryFolder folder;
  final int documentCount;
  final int childFolderCount;
  final bool selecting;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final actions = {
      context.l10n.rename: onRename,
      context.l10n.moveTo: onMove,
      context.l10n.delete: onDelete,
    };
    return _AnimatedCard(
      selected: selected,
      child: _EntryHitTarget(
        selecting: selecting,
        selected: selected,
        onOpen: onOpen,
        onSelect: onToggleSelect,
        secondaryActions: actions,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      selected ? Icons.check_rounded : Icons.folder_rounded,
                      key: ValueKey(selected),
                      size: 30,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const Spacer(),
                  if (!selecting) _EntryMenu(actions: actions),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                folder.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700, height: 1.15),
              ),
              const Spacer(),
              Text(
                context.l10n.folderContents(documentCount, childFolderCount),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      context.l10n.openFolder,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.document,
    required this.folderPath,
    required this.selecting,
    required this.selected,
    required this.onToggleSelect,
    required this.onOpen,
    required this.onFavorite,
    required this.onRename,
    required this.onMove,
    required this.onExport,
    required this.onSummary,
    required this.onDelete,
  });
  final LibraryDocument document;
  final String? folderPath;
  final bool selecting;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onOpen;
  final VoidCallback onFavorite;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onExport;
  final VoidCallback onSummary;
  final VoidCallback onDelete;

  static final _markdownStripPattern = RegExp(r'[#*_>`\[\]()]');
  static final _whitespaceCollapsePattern = RegExp(r'\s+');
  static final Map<String, ({String content, String preview})> _previewCache =
      {};

  static String _previewFor(LibraryDocument document) {
    final cached = _previewCache[document.id];
    if (cached != null && identical(cached.content, document.content)) {
      return cached.preview;
    }
    // A three-line card never needs to scan the rest of a long document.
    final previewSource = document.content.length > 1200
        ? document.content.substring(0, 1200)
        : document.content;
    final markup = documentKindOf(document.extension) == DocumentKind.markup;
    var preview = markup ? htmlToMarkdown(previewSource) : previewSource;
    if (document.isMarkdown || markup) {
      preview = preview.replaceAll(_markdownStripPattern, '');
    }
    preview = preview.replaceAll(_whitespaceCollapsePattern, ' ').trim();
    _previewCache.remove(document.id);
    _previewCache[document.id] = (content: document.content, preview: preview);
    if (_previewCache.length > 256) {
      _previewCache.remove(_previewCache.keys.first);
    }
    return preview;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = _previewFor(document);
    final actions = {
      context.l10n.rename: onRename,
      context.l10n.moveTo: onMove,
      context.l10n.exportLabel: onExport,
      context.l10n.summaryAction: onSummary,
      context.l10n.delete: onDelete,
    };
    return _AnimatedCard(
      selected: selected,
      child: _EntryHitTarget(
        selecting: selecting,
        selected: selected,
        onOpen: onOpen,
        onSelect: onToggleSelect,
        secondaryActions: actions,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Same 52-high top row as the folder card (its icon box):
              // without it this row is only as tall as the 48-high icon
              // buttons, and the "..." menu sits 2px higher than a
              // folder's in the same grid row.
              SizedBox(
                height: 52,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        document.extension.toUpperCase(),
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const Spacer(),
                    if (selecting)
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          key: ValueKey(selected),
                          color: selected ? scheme.primary : scheme.outline,
                        ),
                      )
                    else ...[
                      IconButton(
                        tooltip: document.isFavorite
                            ? context.l10n.unfavorite
                            : context.l10n.favorite,
                        onPressed: onFavorite,
                        icon: Icon(
                          document.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          color: document.isFavorite ? scheme.primary : null,
                        ),
                      ),
                      _EntryMenu(actions: actions),
                    ],
                  ],
                ),
              ),
              if (folderPath != null && folderPath!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  folderPath!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: Theme.of(context).colorScheme.primary),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                '${document.title}.${document.extension}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700, height: 1.15),
              ),
              const SizedBox(height: 10),
              Expanded(
                // Lines from the height actually left: the card is
                // fixed-height and a two-line title (or a folder
                // path) squeezes this space below three lines, and
                // maxLines: 3 then clipped the third line in half
                // instead of ellipsizing the second.
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final style = Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          height: 1.45,
                        );
                    final fontSize = style?.fontSize ?? 14;
                    final lineHeight =
                        MediaQuery.textScalerOf(context).scale(fontSize) * 1.45;
                    final lines = (constraints.maxHeight / lineHeight)
                        .floor()
                        .clamp(1, 3);
                    return Text(
                      preview.isEmpty ? context.l10n.emptyDocument : preview,
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    );
                  },
                ),
              ),
              const Divider(),
              Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 15,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      _relativeDate(context, document.updatedAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _relativeDate(BuildContext context, DateTime date) {
  final difference = DateTime.now().difference(date);
  if (difference.inMinutes < 1) return context.l10n.now;
  if (difference.inHours < 1) {
    return context.l10n.minutesAgo(difference.inMinutes);
  }
  if (difference.inDays < 1) return context.l10n.hoursAgo(difference.inHours);
  if (difference.inDays < 7) return context.l10n.daysAgo(difference.inDays);
  return MaterialLocalizations.of(context).formatCompactDate(date);
}

/// Reports its child's laid-out size once per change, after the frame. Used
/// to keep the library's scroll offset in step with the pinned header, whose
/// height is not fixed (a release notice makes it taller, multi-select mode
/// makes it a little shorter).
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureSizeRenderObject(onChange);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _MeasureSizeRenderObject renderObject,
  ) {
    renderObject.onChange = onChange;
  }
}

class _MeasureSizeRenderObject extends RenderProxyBox {
  _MeasureSizeRenderObject(this.onChange);

  ValueChanged<Size> onChange;
  Size? _previous;

  @override
  void performLayout() {
    super.performLayout();
    final size = child?.size ?? Size.zero;
    if (size == _previous) return;
    _previous = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(size));
  }
}
