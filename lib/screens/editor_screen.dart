import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../l10n/l10n.dart';
import '../models/bookmark.dart';
import '../models/app_settings.dart';
import '../models/library_document.dart';
import '../models/reading_voice.dart';
import '../services/bundled_reader_fonts.dart';
import '../services/desktop_header_colors.dart';
import '../services/document_io.dart';
import '../services/document_kind.dart';
import '../services/document_search.dart';
import '../services/document_sections.dart';
import '../services/html_preview.dart';
import '../services/tts/reading_voice_engines.dart';
import '../services/tts/remote_speech_client.dart';
import '../services/tts/tts_playback.dart';
import '../state/app_controller.dart';
import '../theme/sepia_motion.dart';
import '../theme/sepia_theme.dart';
import '../widgets/document_search_bar.dart';
import '../widgets/markdown_search_highlight.dart';
import '../widgets/markdown_view.dart';
import '../widgets/primary_shortcut.dart';
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';
import '../widgets/summary_batch_card.dart';
import '../widgets/top_bar.dart';
import 'bookmarks_sheet.dart';
import 'chapter_navigation_sheet.dart';
import 'document_ai_chat_sheet.dart';
import 'document_summary_sheet.dart';
import 'listen_sheet.dart';
import 'reader_settings_sheet.dart';
import 'speech_settings_sheet.dart';

String _joinEditorSections(List<String> parts) => parts.join();

/// Inserts a block construct with a blank line on each occupied side. `---`
/// directly under prose is a Setext heading, which the old toolbar produced.
@visibleForTesting
({String text, int cursor}) insertMarkdownBlock(
  String source, {
  required int start,
  required int end,
  required String block,
}) {
  final before = source.substring(0, start);
  final after = source.substring(end);
  final prefix = before.isEmpty || before.endsWith('\n\n')
      ? ''
      : before.endsWith('\n')
      ? '\n'
      : '\n\n';
  final suffix = after.isEmpty
      ? '\n'
      : after.startsWith('\n\n')
      ? ''
      : after.startsWith('\n')
      ? '\n'
      : '\n\n';
  final replacement = '$prefix$block$suffix';
  return (
    text: source.replaceRange(start, end, replacement),
    cursor: start + replacement.length,
  );
}

enum _FindTarget { editor, preview, reader }

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.controller,
    required this.documentId,
  });
  final AppController controller;
  final String documentId;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen>
    with WidgetsBindingObserver {
  late final _EditorTextController _contentController;
  var _editorFieldKey = GlobalKey();
  final _screenFocus = FocusNode(debugLabel: 'Document');
  final _editorFocus = FocusNode(debugLabel: 'Editor');
  final _previewFocus = FocusNode(debugLabel: 'Preview');
  late final _findFocus = FocusNode(
    debugLabel: 'Find in document',
    onKeyEvent: _onFindKey,
  );
  final _findController = TextEditingController();
  final _previewScroll = ItemScrollController();
  final _findLineKey = GlobalKey();
  Timer? _findTimer;
  int _findRevision = 0;
  _FindTarget? _findTarget;
  List<DocumentMatch> _matches = const [];
  int _matchIndex = 0;
  bool _finding = false;
  int _draftRevision = 0;
  FocusNode? _findReturnFocus;
  LibraryDocument? _fullPreviewSnapshot;

  DocumentMatch? get _activeMatch =>
      _matches.isEmpty ? null : _matches[_matchIndex];
  late final TextEditingController _titleController;
  late String _observedContent;
  late String _observedTitle;
  final UndoHistoryController _undoController = UndoHistoryController();
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();

  /// Typing must not rebuild the whole screen. These notifiers let only the
  /// small widgets that actually depend on the text rebuild: the save
  /// indicator, the status bar counters, and the (debounced) live preview.
  final ValueNotifier<bool> _dirty = ValueNotifier(false);
  final ValueNotifier<({int words, int minutes})> _stats = ValueNotifier((
    words: 0,
    minutes: 0,
  ));
  late final ValueNotifier<String> _previewContent;

  Timer? _saveTimer;
  Future<void> _saveQueue = Future.value();
  Timer? _statsTimer;
  Timer? _previewTimer;
  Timer? _readerControlsTimer;
  bool _readingMode = false;
  bool? _lastAutoHide;

  /// Reader chrome visibility, as a notifier rather than as state.
  ///
  /// It used to be a plain field flipped with setState, which rebuilt the
  /// whole reader — including the document — every time the controls faded
  /// in or out or the auto-hide timer fired. On a 180 kB document that
  /// rebuild measured ~18 ms, so simply tapping the screen cost most of a
  /// frame. Only the chrome listens to this now.
  final ValueNotifier<bool> _readerControls = ValueNotifier(true);
  bool _showPreview = false;
  bool _previewReady = !kIsWeb;
  Animation<double>? _openingAnimation;
  late String _untitled;
  bool _reportedSaveFailure = false;
  bool _closing = false;
  String? _activeBookmarkPopupId;

  /// The document title is a plain label until it is tapped.
  ///
  /// It used to be a live TextField sitting in the AppBar, which made it the
  /// first focusable node of this route: every time a modal sheet on top of
  /// the editor closed, focus restoration landed on it, selecting the title
  /// and popping the soft keyboard as though a rename had been requested.
  /// A label cannot be focused, so there is nothing left to land on.
  bool _editingTitle = false;
  final FocusNode _titleFocus = FocusNode();

  /// Selecting text must not raise the keyboard.
  ///
  /// EditableText requests focus on every selection change that is
  /// not keyboard-driven (long-press, drag, double-tap, handle
  /// drag), and focus on a text field means the soft keyboard — so
  /// merely selecting a passage to copy or ask about popped the
  /// keyboard over the document. Only a short, still tap is an
  /// explicit "edit here".
  ///
  /// While a pointer is down on the field and the field was not
  /// already focused, a guard timer (and any drag past touch slop)
  /// blocks the focus request EditableText is about to make. The
  /// block stays in place after a selection gesture ends, so
  /// dragging the selection handles cannot raise the keyboard
  /// either; the next pointer down on the field re-arms it, and a
  /// tap then focuses explicitly on release. A double-tap whose
  /// first tap was what focused the field is selection too, so
  /// focus is handed back once the word is selected. Selecting
  /// while already editing changes nothing: the keyboard was
  /// asked for before the selection started.
  Timer? _editorSelectionGuardTimer;
  int? _editorPointerId;
  Offset? _editorPointerDownPosition;
  Duration? _editorPointerDownStamp;
  bool _editorFocusedAtPointerDown = false;
  bool _editorGuardFired = false;
  Duration? _lastEditorTapStamp;
  Offset? _lastEditorTapPosition;
  bool _lastEditorTapGainedFocus = false;

  /// The double-tap that selected a word, so a third tap right
  /// after it (paragraph selection) is still selection and does
  /// not fall through to the single-tap edit focus.
  Duration? _lastEditorSelectionTapStamp;
  Offset? _lastEditorSelectionTapPosition;

  /// Driven through the TextField's own canRequestFocus: mutating
  /// the node directly is overwritten on the next rebuild.
  bool _editorCanRequestFocus = true;

  void _setEditorCanRequestFocus(bool value) {
    _editorFocus.canRequestFocus = value;
    if (_editorCanRequestFocus != value && mounted) {
      setState(() => _editorCanRequestFocus = value);
    }
  }

  /// Desktop has no soft keyboard to keep down, and selection
  /// there is routinely followed by typing over it (double-click
  /// a word, type the replacement): the guard would hand focus
  /// away and eat that. It only applies where focus raises a
  /// virtual keyboard.
  bool get _selectionGuardApplies =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  void _onEditorPointerDown(PointerDownEvent event) {
    if (!_selectionGuardApplies) return;
    if (_editorPointerId != null || event.buttons != kPrimaryButton) return;
    _editorPointerId = event.pointer;
    _editorPointerDownPosition = event.position;
    _editorPointerDownStamp = event.timeStamp;
    _editorFocusedAtPointerDown = _editorFocus.hasFocus;
    _editorGuardFired = false;
    if (_editorFocusedAtPointerDown) return;
    // Re-arm after a previous selection gesture left focus blocked;
    // the guard below re-blocks if this press turns into selection.
    _setEditorCanRequestFocus(true);
    // A press still down after this is heading for a long-press
    // selection (which fires at 500 ms and would request focus).
    _editorSelectionGuardTimer = Timer(const Duration(milliseconds: 250), () {
      if (_editorPointerId == event.pointer && !_editorFocus.hasFocus) {
        _editorGuardFired = true;
        _setEditorCanRequestFocus(false);
      }
    });
  }

  void _onEditorPointerMove(PointerMoveEvent event) {
    if (event.pointer != _editorPointerId ||
        _editorFocusedAtPointerDown ||
        _editorPointerDownPosition == null) {
      return;
    }
    if ((event.position - _editorPointerDownPosition!).distance <= 18) return;
    // A drag is a selection (or a scroll), never an edit request.
    _editorSelectionGuardTimer?.cancel();
    _setEditorCanRequestFocus(false);
    if (_editorFocus.hasFocus) _screenFocus.requestFocus();
  }

  void _onEditorPointerUp(PointerUpEvent event) {
    if (event.pointer != _editorPointerId) return;
    _editorSelectionGuardTimer?.cancel();
    _editorPointerId = null;
    final downStamp = _editorPointerDownStamp;
    final downPosition = _editorPointerDownPosition;
    _editorPointerDownStamp = null;
    _editorPointerDownPosition = null;
    if (downStamp == null || downPosition == null) return;
    final still = (event.position - downPosition).distance <= 18;
    if (!still) {
      _lastEditorTapStamp = null;
      _lastEditorTapPosition = null;
      _lastEditorTapGainedFocus = false;
      // Leave canRequestFocus blocked (see above) when this was a
      // selection from an unfocused field; the recognizers that run
      // after this listener, and later handle drags, must not focus.
      return;
    }
    final heldLong =
        _editorGuardFired ||
        event.timeStamp - downStamp >= const Duration(milliseconds: 500);
    if (heldLong && !_editorFocusedAtPointerDown) {
      _lastEditorTapStamp = null;
      _lastEditorTapPosition = null;
      _lastEditorTapGainedFocus = false;
      // A long press that selected text is selection: leave focus
      // blocked. One that selected nothing was a slow tap to edit,
      // so focus once the recognizers have had their say.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_editorFocus.hasFocus &&
            _contentController.selection.isCollapsed) {
          _setEditorCanRequestFocus(true);
          _editorFocus.requestFocus();
        }
      });
      return;
    }
    final selectionStamp = _lastEditorSelectionTapStamp;
    final selectionPosition = _lastEditorSelectionTapPosition;
    if (!_editorFocusedAtPointerDown &&
        selectionStamp != null &&
        selectionPosition != null &&
        event.timeStamp - selectionStamp < const Duration(milliseconds: 350) &&
        (event.position - selectionPosition).distance <= 40) {
      // Third (or later) tap of a selection sequence: paragraph
      // selection, still not editing. Keep the keyboard down and
      // the block in place for the handles.
      _lastEditorSelectionTapStamp = event.timeStamp;
      _lastEditorSelectionTapPosition = event.position;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!_contentController.selection.isCollapsed) {
          _setEditorCanRequestFocus(false);
          if (_editorFocus.hasFocus) _screenFocus.requestFocus();
        }
      });
      return;
    }
    final lastStamp = _lastEditorTapStamp;
    final lastPosition = _lastEditorTapPosition;
    final isDoubleTap =
        lastStamp != null &&
        lastPosition != null &&
        event.timeStamp - lastStamp < const Duration(milliseconds: 350) &&
        (event.position - lastPosition).distance <= 40;
    if (isDoubleTap && _lastEditorTapGainedFocus) {
      // The second tap selected a word; that is selection, not
      // editing, so hand focus back and keep the keyboard down.
      _lastEditorTapStamp = null;
      _lastEditorTapPosition = null;
      _lastEditorTapGainedFocus = false;
      _lastEditorSelectionTapStamp = event.timeStamp;
      _lastEditorSelectionTapPosition = event.position;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_editorFocus.hasFocus &&
            !_contentController.selection.isCollapsed) {
          _setEditorCanRequestFocus(false);
          _screenFocus.requestFocus();
        }
      });
      return;
    }
    _lastEditorTapStamp = event.timeStamp;
    _lastEditorTapPosition = event.position;
    _lastEditorTapGainedFocus = !_editorFocusedAtPointerDown;
    if (!_editorFocusedAtPointerDown) {
      _setEditorCanRequestFocus(true);
      _editorFocus.requestFocus();
    }
  }

  void _onEditorPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _editorPointerId) return;
    _editorSelectionGuardTimer?.cancel();
    _editorPointerId = null;
    _editorPointerDownStamp = null;
    _editorPointerDownPosition = null;
    if (_editorFocusedAtPointerDown) _setEditorCanRequestFocus(true);
  }

  /// Long documents are edited one section at a time.
  ///
  /// Flutter's EditableText lays out the whole string on every keystroke and
  /// has no viewport culling, so the cost scales with the document: measured
  /// in this repo's own probe, a keystroke costs ~42 ms with ~90 000
  /// characters in the field and ~10 ms with an ~8 000 character slice of the
  /// same text. Nothing in this screen can make the first number smaller —
  /// the only lever is how much text is in the field, so above
  /// [sectionedEditingThreshold] the field holds one section and the rest of
  /// the document is held aside in [_sectionPrefix] / [_sectionSuffix].
  bool _sectioned = false;
  List<EditableSection> _editSections = const [];
  int _editSectionIndex = 0;
  String _sectionPrefix = '';
  String _sectionSuffix = '';
  int _outsideSectionWords = 0;
  bool _programmaticTextChange = false;

  /// Whether this document is long enough, and has enough structure, for
  /// sectioned editing to actually do something. When it is not — a short
  /// note like the welcome document, or anything under two slices — the
  /// "edit by chapter" control is hidden entirely rather than shown as a
  /// switch that changes nothing. Computed from the whole document, never
  /// from the [AppSettings.sectionedEditing] preference, so the control
  /// still reappears to let the setting be turned back on.
  bool _sectionable = false;

  /// Built the first time the user asks to listen, and released on the way
  /// out of reading mode — a speech backend (and, for the neural engine
  /// coming later, its model) has no business staying resident while
  /// somebody is only reading.
  TtsPlaybackController? _tts;
  late final _voiceEngines = ReadingVoiceEngines(
    settings: () => widget.controller.settings,
    remoteStore: widget.controller.remoteSpeech,
  );
  String? _requestedReaderFont;

  /// Identifies which backend the player currently holds, so a settings
  /// change swaps it instead of silently reading in the old voice.
  Object? _engineKey;

  /// The last speech error already shown to the user, so a failure that
  /// arrives through the controller listener (one that lands after playback
  /// has started) is not also announced by [_startListening], and is not
  /// repeated on every subsequent notification.
  String? _surfacedTtsError;

  /// True only while [_startListening] is bringing a voice up. In that window
  /// it, not the controller listener, decides what the user is told — so a
  /// neural failure that is about to be papered over by the system-voice
  /// fallback is not flashed on screen first.
  LibraryDocument? _listenStartingFor;
  bool get _listenStarting =>
      _listenStartingFor != null &&
      identical(_listenStartingFor, _readerSourceSnapshot);

  /// `.html` is shown as a rendered preview by default, with the source one
  /// tap away. The conversion is memoised because it walks the whole file.
  var _showMarkupSource = false;

  /// Measured height of the floating summary-batch card (0 while no
  /// batch shows or the keyboard hides it), so the editor and the
  /// preview can leave compensating bottom padding and the end of
  /// the text can scroll clear of the card.
  double _batchCardHeight = 0;
  String? _markupSource;
  String? _markupResult;
  LibraryDocument? _readerSourceSnapshot;

  LibraryDocument? get _stored =>
      widget.controller.documentById(widget.documentId);

  @override
  void initState() {
    super.initState();
    final document = _stored;
    final content = document?.content ?? '';
    final sections = content.length >= sectionedEditingThreshold
        ? editableSectionsOf(content)
        : const <EditableSection>[];
    _sectionable = sections.length >= 2;
    _configureSections(content, index: 0, sections: sections);
    _contentController = _EditorTextController(text: _sectionText(content))
      ..addListener(_onChanged);
    _titleController = TextEditingController(text: document?.title)
      ..addListener(_onTitleChanged);
    _observedContent = _contentController.text;
    _observedTitle = _titleController.text;
    _previewContent = ValueNotifier(_contentController.text);
    _stats.value = _currentStats();
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus && _editingTitle && mounted) {
        setState(() => _editingTitle = false);
      }
    });
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_refresh);
    _prepareReaderFont();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _untitled = context.l10n.untitled;
    if (_previewReady || _openingAnimation != null) return;
    final opening = ModalRoute.of(context)?.animation;
    if (opening == null || opening.isCompleted) {
      _previewReady = true;
    } else {
      _openingAnimation = opening..addStatusListener(_onOpeningStatus);
    }
  }

  void _onOpeningStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _openingAnimation?.removeStatusListener(_onOpeningStatus);
    _openingAnimation = null;
    setState(() => _previewReady = true);
    if (_findTarget == _FindTarget.preview) _revealMatch();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(_updateWakeLock(resumed: state == AppLifecycleState.resumed));
    // dispose is not guaranteed when Android/iOS suspends or kills a process.
    // Flush the debounce while the app still has execution time.
    if (state != AppLifecycleState.resumed && _dirty.value) {
      unawaited(_save());
    }
  }

  @override
  void dispose() {
    _openingAnimation?.removeStatusListener(_onOpeningStatus);
    _editorSelectionGuardTimer?.cancel();
    _findTimer?.cancel();
    _findRevision++;
    _findController.dispose();
    _findFocus.dispose();
    _screenFocus.dispose();
    _editorFocus.dispose();
    _previewFocus.dispose();
    unawaited(_updateWakeLock(resumed: false));
    _saveTimer?.cancel();
    _statsTimer?.cancel();
    _previewTimer?.cancel();
    _readerControlsTimer?.cancel();
    _readerControls.dispose();
    _tts?.dispose();
    if (_dirty.value) unawaited(_save());
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_refresh);
    _undoController.dispose();
    _dirty.dispose();
    _stats.dispose();
    _previewContent.dispose();
    _contentController.dispose();
    _titleController.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  ({int words, int minutes}) _currentStats() {
    final words =
        _outsideSectionWords + countDocumentWords(_contentController.text);
    return (words: words, minutes: (words / 220).ceil());
  }

  void _refresh() {
    if (!mounted) return;
    _prepareReaderFont();
    unawaited(_updateWakeLock());
    final autoHide = widget.controller.settings.autoHideReaderControls;
    if (_readingMode && autoHide != _lastAutoHide) _showReaderControls();
    setState(() {});
  }

  void _prepareReaderFont() {
    final family = widget.controller.settings.readerFont;
    if (family == _requestedReaderFont ||
        BundledReaderFonts.isAvailable(family)) {
      return;
    }
    _requestedReaderFont = family;
    unawaited(
      widget.controller.loadReaderFont().then((_) {
        if (mounted && widget.controller.settings.readerFont == family) {
          setState(() {});
        }
      }),
    );
  }

  void _onChanged() {
    final text = _contentController.text;
    if (text == _observedContent) return;
    _observedContent = text;
    if (_programmaticTextChange) return;
    _draftRevision++;
    // No setState here: rebuilding the whole editor on every keystroke made
    // large documents crawl (a full document copy, two regex passes over the
    // entire text for the counters, and a live markdown re-render).
    if (_findTarget == _FindTarget.editor ||
        _findTarget == _FindTarget.preview) {
      _scheduleFind();
    }
    _dirty.value = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _save);
    _statsTimer?.cancel();
    _statsTimer = Timer(const Duration(milliseconds: 400), () {
      _stats.value = _currentStats();
    });
    _previewTimer?.cancel();
    // Keep the preview text current even while it is off screen: a hidden
    // ValueNotifier has no listeners, so this costs nothing, and it means a
    // narrow->wide layout change (rotate, unfold, split-screen) reveals an
    // up-to-date preview instead of the text as it was when the editor opened.
    _previewTimer = Timer(const Duration(milliseconds: 400), () {
      _previewContent.value = _contentController.text;
    });
  }

  void _onTitleChanged() {
    final title = _titleController.text;
    if (title == _observedTitle) return;
    _observedTitle = title;
    _draftRevision++;
    _dirty.value = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _save);
  }

  /// The full document, with the section currently in the field spliced back
  /// into the text held aside around it.
  String get _fullContent => _sectioned
      ? '$_sectionPrefix${_contentController.text}$_sectionSuffix'
      : _contentController.text;

  LibraryDocument get _draft {
    final document = _stored!;
    return document.copyWith(
      title: _titleController.text.trim().isEmpty
          ? _untitled
          : _titleController.text.trim(),
      content: _fullContent,
    );
  }

  /// Whether sectioned editing would produce more than one slice for
  /// [content] — the test for showing the "edit by chapter" control at all.
  static bool _isSectionable(String content) =>
      content.length >= sectionedEditingThreshold &&
      editableSectionsOf(content).length >= 2;

  /// Recomputes [_sectionable] after an edit may have pushed the document
  /// across the threshold, and repaints the app bar if it changed.
  void _refreshSectionable() {
    final next = _isSectionable(_fullContent);
    if (next != _sectionable && mounted) {
      setState(() => _sectionable = next);
    }
  }

  /// Decides whether [content] is edited whole or in slices, and selects
  /// which slice. Does not touch the text field — callers set that up.
  void _configureSections(
    String content, {
    required int index,
    List<EditableSection>? sections,
  }) {
    final needsSectioning =
        widget.controller.settings.sectionedEditing &&
        content.length >= sectionedEditingThreshold;
    if (!needsSectioning) {
      _sectioned = false;
      _editSections = const [];
      _editSectionIndex = 0;
      _sectionPrefix = '';
      _sectionSuffix = '';
      _outsideSectionWords = 0;
      return;
    }
    sections ??= editableSectionsOf(content);
    if (sections.length < 2) {
      _sectioned = false;
      _editSections = const [];
      _editSectionIndex = 0;
      _sectionPrefix = '';
      _sectionSuffix = '';
      _outsideSectionWords = 0;
      return;
    }
    _sectioned = true;
    _editSections = sections;
    _editSectionIndex = index.clamp(0, sections.length - 1);
    final section = sections[_editSectionIndex];
    _sectionPrefix = content.substring(0, section.start);
    _sectionSuffix = content.substring(section.end);
    // Only the active slice changes while typing. Recounting the immutable
    // prefix and suffix every 400 ms made sectioned editing scan the entire
    // book despite keeping only one chapter in EditableText.
    _outsideSectionWords =
        countDocumentWords(_sectionPrefix) + countDocumentWords(_sectionSuffix);
  }

  String _sectionText(String content) {
    if (!_sectioned) return content;
    final section = _editSections[_editSectionIndex];
    return content.substring(section.start, section.end);
  }

  /// Keep the latest draft when re-slicing: another keystroke can arrive
  /// while the first snapshot is being written.
  Future<void> _openSection(int index) async {
    _closeFind(restoreFocus: false);
    if (_dirty.value && !await _save()) return;
    if (!mounted || _stored == null) return;
    _reshapeEditor(index);
  }

  void _reshapeEditor(int index) {
    final content = _fullContent;
    final wasEditing = _editorFocus.hasFocus;
    setState(() {
      _configureSections(content, index: index);
      _replaceEditorText(_sectionText(content));
    });
    if (!wasEditing && _selectionGuardApplies) {
      // The field is rebuilt under a new key; focus restoration must
      // not land on it and raise the keyboard for a section switch
      // the user made without asking to edit.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _editorFocus.hasFocus) _screenFocus.requestFocus();
      });
    }
  }

  void _replaceEditorText(String text) {
    _editorFieldKey = GlobalKey();
    _programmaticTextChange = true;
    try {
      _contentController.match = null;
      _contentController.value = TextEditingValue(
        text: text,
        selection: const TextSelection.collapsed(offset: 0),
      );
    } finally {
      _programmaticTextChange = false;
    }
    _previewContent.value = text;
    _stats.value = _currentStats();
  }

  /// Persists what is on screen. Returns false when it could not: the editor
  /// stays dirty, so the text is kept and the next edit (or close) tries again.
  Future<bool> _save() async {
    _saveTimer?.cancel();
    // A sync can remove the document while it is open. Writing it back would
    // revive a deletion made elsewhere, and there is nothing to write to.
    if (_stored == null) {
      _dirty.value = false;
      return true;
    }
    // Snapshot exactly what is being persisted, before the await.
    final savedContent = _contentController.text;
    final savedTitle = _titleController.text;
    final persistedTitle = savedTitle.trim().isEmpty
        ? _untitled
        : savedTitle.trim();
    final prefix = _sectionPrefix;
    final suffix = _sectionSuffix;
    final wasSectioned = _sectioned;
    final revision = _draftRevision;
    final operation = _saveQueue.then(
      (_) => _persistSnapshot(
        title: persistedTitle,
        revision: revision,
        sectionContent: savedContent,
        prefix: prefix,
        suffix: suffix,
        wasSectioned: wasSectioned,
      ),
    );
    _saveQueue = operation.then<void>((_) {}, onError: (_, _) {});
    try {
      await operation;
      if (mounted && _reportedSaveFailure) {
        setState(() => _reportedSaveFailure = false);
      }
      return true;
    } catch (error) {
      debugPrint('sepia: saving the document failed: $error');
      if (mounted) {
        _dirty.value = true;
        if (!_reportedSaveFailure) {
          setState(() => _reportedSaveFailure = true);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.l10n.saveFailed),
              action: SnackBarAction(
                label: context.l10n.saveAppearance,
                onPressed: _save,
              ),
            ),
          );
        }
      }
      return false;
    }
  }

  Future<void> _persistSnapshot({
    required String title,
    required int revision,
    required String sectionContent,
    required String prefix,
    required String suffix,
    required bool wasSectioned,
  }) async {
    // Splicing a multi-megabyte book creates another full-size string. Keep
    // that allocation off the UI isolate; the captured pieces also guarantee
    // this save cannot accidentally include text typed after it started.
    final sectionParts = [prefix, sectionContent, suffix];
    final fullLength = prefix.length + sectionContent.length + suffix.length;
    final fullContent = !wasSectioned
        ? sectionContent
        : !kIsWeb && fullLength >= 256 * 1024
        ? await compute(_joinEditorSections, sectionParts)
        : _joinEditorSections(sectionParts);
    final document = _stored;
    if (document == null) return;
    final draft = document.copyWith(title: title, content: fullContent);
    await widget.controller.updateDocument(draft, notify: false);
    // The write above is what mattered; if the editor was torn down during it
    // (dispose() calls _save() for a still-dirty document) there is nothing
    // left to reconcile, and the controllers below are already disposed.
    if (!mounted) return;
    // Only mark the editor clean if nothing was typed during the await.
    // Clearing it unconditionally dropped a keystroke that landed mid-save:
    // the flag then said "saved", so _close() skipped its flush and dispose()
    // cancelled the pending timer. A still-dirty flag just means the queued
    // timer (or _close) will persist the newer text.
    if (_draftRevision == revision) {
      _dirty.value = false;
    }
    // A sectioned document is already known to be sectionable. Rebuilding
    // and parsing the complete document after every autosave defeated the
    // point of editing only one chapter at a time.
    if (!_sectioned) _refreshSectionable();
  }

  /// The document as reading mode should show it: `.html` becomes markdown
  /// unless the source was explicitly asked for, everything else is itself.
  LibraryDocument get _readerDocument => _renderedDocument(
    _readerSourceSnapshot ?? _draft,
    asSource: _showMarkupSource,
  );

  LibraryDocument _renderedDocument(
    LibraryDocument draft, {
    bool asSource = false,
  }) {
    final isMarkup = documentKindOf(draft.extension) == DocumentKind.markup;
    // Source view, and every non-HTML document, is shown as it is — an
    // .html file read as source lands in the code viewer, which is what
    // "show me the source" should mean.
    if (!isMarkup || asSource) return draft;
    if (_markupSource != draft.content) {
      _markupSource = draft.content;
      _markupResult = htmlToMarkdown(draft.content);
    }
    return draft.copyWith(content: _markupResult!, extension: 'md');
  }

  ReadingVoice get _effectiveVoice =>
      ReadingVoice.fromGlobal(widget.controller.settings);

  Future<void> _ensureEngine(ReadingVoice voice) async {
    final wanted = _voiceEngines.keyFor(voice);
    if (_tts == null) {
      _engineKey = wanted;
      _tts = TtsPlaybackController(engine: _voiceEngines.build(voice))
        ..addListener(_onSpeechChanged);
      return;
    }
    if (_engineKey == wanted) return;
    _engineKey = wanted;
    await _tts!.useEngine(_voiceEngines.build(voice));
  }

  /// Keeps the page under the voice: when the reader moves on to a chunk
  /// that is not the one on screen, scroll to it.
  void _onSpeechChanged() {
    if (!mounted) return;
    final controller = _tts;
    if (controller == null) return;
    // A failure that lands after playback has already begun (the engine loses
    // its audio route mid-chapter) surfaces here — the checks in
    // [_startListening] all ran before the first utterance was spoken. During
    // start-up, though, _startListening is in charge (see [_listenStarting]).
    if (!_listenStarting) _surfaceTtsError();
    // No setState: the player bar listens to the controller itself. Calling
    // it here would rebuild the whole document once per sentence.
    if (!controller.isPlaying || _findTarget == _FindTarget.reader) return;
    final target = controller.currentChunkIndex;
    if (target == null || !_itemScrollController.isAttached) return;
    final visible = _itemPositionsListener.itemPositions.value;
    final onScreen = visible.any(
      (position) =>
          position.index == target &&
          position.itemLeadingEdge >= -0.1 &&
          position.itemLeadingEdge < 0.85,
    );
    if (onScreen) return;
    if (context.reducedMotion) {
      _itemScrollController.jumpTo(index: target, alignment: 0.18);
    } else {
      _itemScrollController.scrollTo(
        index: target,
        alignment: 0.18,
        duration: SepiaMotion.slow,
        curve: SepiaMotion.curve,
      );
    }
  }

  /// Shows the "voice failed" message once per distinct error. Called both
  /// from [_startListening] (a backend that will not start) and from the
  /// controller listener (a backend that dies mid-chapter); [_surfacedTtsError]
  /// keeps the two from doubling up, and resets when the error clears so the
  /// next listen can report its own.
  void _surfaceTtsError() {
    final error = _tts?.error;
    if (error == null) {
      _surfacedTtsError = null;
      return;
    }
    if (error == _surfacedTtsError) return;
    _surfacedTtsError = error;
    if (!mounted) return;
    final message =
        error == RemoteSpeechException.languageUnavailable.toString()
        ? context.l10n.ttsLanguageUnavailable
        : context.l10n.ttsFailed(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openListenSheet() async {
    if (_listenStarting) return;
    final document = _readerDocument;
    final sections = sectionsOf(document);
    final here = _topVisibleChunk?.index;
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) => ListenSheet(
        sections: sections,
        currentChunkIndex: here,
        onPick: (section) {
          Navigator.pop(sheetContext);
          unawaited(_startListening(document, section));
        },
      ),
    );
  }

  Future<void> _startListening(
    LibraryDocument document,
    DocumentSection section, {
    bool startPaused = false,
  }) async {
    final session = _readerSourceSnapshot;
    if (session == null || _listenStarting) return;
    // While this runs, _startListening owns error reporting: the controller
    // listener must not pop the neural error it is about to swallow by
    // falling back to the system voice. Mid-chapter failures, which arrive
    // after this returns, are the listener's to surface.
    _listenStartingFor = session;
    try {
      final voice = _effectiveVoice;
      await _ensureEngine(voice);
      if (!mounted || !identical(_readerSourceSnapshot, session)) return;
      // One rebuild, to put the player bar's listener into the tree. Every
      // update after this comes through the listener instead.
      setState(() {});
      final controller = _tts!;

      Future<TtsStartResult> run(String? voiceId) async {
        final result = await controller.start(
          document: document,
          section: section,
          voiceId: voiceId,
          rate: voice.rate,
          pitch: voice.pitch,
          startPaused: startPaused,
        );
        return result == TtsStartResult.playing && controller.error != null
            ? TtsStartResult.failed
            : result;
      }

      var result = await run(voice.systemVoice);
      if (!mounted || !identical(_readerSourceSnapshot, session)) return;

      // A neural voice depends on a downloaded model, native inference and the
      // device's audio output — three things that can be missing or broken in
      // ways this app cannot fix. Silence is the wrong answer to "read this to
      // me"; falling back to the platform voice and saying so is not.
      if (result == TtsStartResult.failed &&
          _engineKey != ReadingVoiceEngine.system) {
        debugPrint(
          'sepia: speech engine failed, falling back: ${controller.error}',
        );
        _engineKey = ReadingVoiceEngine.system;
        await controller.useEngine(_voiceEngines.systemEngine());
        if (!mounted || !identical(_readerSourceSnapshot, session)) return;
        final systemVoice = widget.controller.settings.ttsVoiceId;
        result = await run(systemVoice.isEmpty ? null : systemVoice);
        if (!mounted || !identical(_readerSourceSnapshot, session)) return;
        if (result == TtsStartResult.playing) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.ttsFellBackToSystem)),
          );
        }
      }

      if (result == TtsStartResult.failed) {
        _surfaceTtsError();
      } else if (result == TtsStartResult.empty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.ttsNothingToRead)));
      } else if (result == TtsStartResult.playing) {
        _showReaderControls();
      }
    } finally {
      if (identical(_listenStartingFor, session)) _listenStartingFor = null;
    }
  }

  Future<void> _updateWakeLock({bool? resumed}) async {
    final active =
        resumed ??
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    try {
      await WakelockPlus.toggle(
        enable:
            active && _readingMode && widget.controller.settings.keepScreenOn,
      );
    } catch (error) {
      debugPrint('sepia: screen wake lock unavailable: $error');
    }
  }

  void _enterReadingMode() {
    if (_stored == null) return;
    _closeFind(restoreFocus: false);
    _screenFocus.requestFocus();
    // Reuse one source object for the whole reading session so the
    // identity-keyed Markdown chunk cache survives bookmark/chapter actions.
    _readerSourceSnapshot = _draft;
    _readerControls.value = true;
    setState(() => _readingMode = true);
    unawaited(_updateWakeLock());
    _scheduleReaderControlsHide();
  }

  /// The topmost chunk currently at least partially visible, or null before
  /// the list has laid out anything yet.
  ItemPosition? get _topVisibleChunk {
    final positions = _itemPositionsListener.itemPositions.value;
    ItemPosition? partial;
    ItemPosition? first;
    for (final position in positions) {
      if (position.itemTrailingEdge <= 0 || position.itemLeadingEdge >= 1) {
        continue;
      }
      if (position.itemLeadingEdge < 0) {
        if (partial == null ||
            position.itemLeadingEdge < partial.itemLeadingEdge) {
          partial = position;
        }
      } else if (first == null ||
          position.itemLeadingEdge < first.itemLeadingEdge) {
        first = position;
      }
    }
    return first ?? partial;
  }

  Future<void> _addBookmarkHere() async {
    final top = _topVisibleChunk;
    if (top == null) return;
    final chunks = chunksForDocument(_readerDocument);
    final index = top.index.clamp(0, chunks.length - 1).toInt();
    final trimmed = chunks[index].replaceAll(RegExp(r'\s+'), ' ').trim();
    final excerpt = trimmed.length > 80
        ? '${trimmed.substring(0, 80)}…'
        : trimmed;
    await widget.controller.addBookmark(
      widget.documentId,
      chunkIndex: index,
      alignment: top.itemLeadingEdge.clamp(0.0, 1.0),
      excerpt: excerpt.isEmpty ? context.l10n.untitled : excerpt,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.l10n.bookmarkAdded),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// The AI button in reading mode: the summary window of the open
  /// document (which itself offers the chat). If the AI is off, that
  /// window already offers to configure it.
  void _openAiSummary() {
    showAppSheet<void>(
      context: context,
      builder: (_) => DocumentSummarySheet(
        controller: widget.controller,
        documentId: widget.documentId,
      ),
    );
  }

  void _askAiAboutSelection(String excerpt) {
    showAppSheet<void>(
      context: context,
      builder: (_) => DocumentAiChatSheet(
        controller: widget.controller,
        documentId: widget.documentId,
        initialExcerpt: excerpt,
      ),
    );
  }

  void _openBookmarksSheet() {
    showAppSheet<void>(
      context: context,
      builder: (sheetContext) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => BookmarksSheet(
          bookmarks: widget.controller.bookmarksForDocument(widget.documentId),
          onOpen: (bookmark) {
            Navigator.pop(sheetContext);
            _scrollToChunk(bookmark.chunkIndex, alignment: bookmark.alignment);
          },
          onRemove: _removeBookmark,
        ),
      ),
    );
  }

  Future<void> _removeBookmark(ReadingBookmark bookmark) async {
    try {
      await widget.controller.removeBookmark(bookmark.id);
    } catch (error) {
      debugPrint('sepia: removing the bookmark failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.saveFailed)));
      }
    }
  }

  Future<void> _openChapterNavigation() async {
    final document = _readerDocument;
    final sections = sectionsOf(document);
    final here = _topVisibleChunk?.index ?? 0;
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) => ChapterNavigationSheet(
        sections: sections,
        currentChunkIndex: here,
        onPick: (section) {
          Navigator.pop(sheetContext);
          _scrollToChunk(section.startChunk);
        },
      ),
    );
  }

  Future<void> _scrollToChunk(int index, {double alignment = 0}) async {
    if (!_itemScrollController.isAttached) return;
    final chunks = chunksForDocument(_readerDocument);
    final target = index.clamp(0, chunks.length - 1).toInt();
    if (context.reducedMotion) {
      _itemScrollController.jumpTo(index: target, alignment: alignment);
      return;
    }
    await _itemScrollController.scrollTo(
      index: target,
      alignment: alignment,
      duration: SepiaMotion.slow,
      curve: SepiaMotion.curve,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_stored == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(context.l10n.documentNotFound)),
      );
    }
    return CallbackShortcuts(
      bindings: _documentShortcuts,
      child: Focus(
        focusNode: _screenFocus,
        autofocus: true,
        skipTraversal: true,
        child: ValueListenableBuilder<bool>(
          valueListenable: _dirty,
          // Crossfade of the shell only: both scaffolds keep their own
          // scroll/focus state, the document is never rebuilt by the
          // animation itself.
          child: SepiaSwitcher(
            child: KeyedSubtree(
              key: ValueKey(_readingMode ? 'reading' : 'editing'),
              child: _readingMode
                  ? _readerOnly(context)
                  : _editorScaffold(context),
            ),
          ),
          builder: (context, dirty, child) => PopScope(
            canPop: !dirty && _findTarget == null,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_findTarget != null) {
                _closeFind();
              } else {
                unawaited(_close());
              }
            },
            child: child!,
          ),
        ),
      ),
    );
  }

  String get _findTooltip =>
      '${context.l10n.documentSearch} ($findShortcutLabel)';

  void _toggleFind({_FindTarget? target}) {
    if (_findTarget != null && (target == null || target == _findTarget)) {
      _closeFind();
    } else {
      _openFind(target: target);
    }
  }

  void _openFind({_FindTarget? target}) {
    if (_stored == null) return;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    target ??=
        _findTarget ??
        (_readingMode
            ? _FindTarget.reader
            : (wide ? _previewFocus.hasFocus : _showPreview)
            ? _FindTarget.preview
            : _FindTarget.editor);
    if (target != _findTarget) {
      if (_findTarget == null) {
        _findReturnFocus = _editorFocus.hasFocus
            ? _editorFocus
            : _previewFocus.hasFocus
            ? _previewFocus
            : null;
      }
      _contentController.match = null;
      setState(() {
        _findTarget = target;
        if (!_readingMode) _showPreview = target == _FindTarget.preview;
      });
      _scheduleFind();
    }
    _readerControlsTimer?.cancel();
    if (_readingMode) _readerControls.value = true;
    _findFocus.requestFocus();
    _findController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _findController.text.length,
    );
  }

  void _closeFind({bool restoreFocus = true}) {
    if (_findTarget == null) return;
    final returnFocus = _findReturnFocus;
    _findFocus.unfocus();
    _findTimer?.cancel();
    _findRevision++;
    _findController.clear();
    _contentController.match = null;
    _findReturnFocus = null;
    setState(() {
      _findTarget = null;
      _matches = const [];
      _matchIndex = 0;
      _finding = false;
      _fullPreviewSnapshot = null;
    });
    if (restoreFocus) {
      final desktop = switch (defaultTargetPlatform) {
        TargetPlatform.linux ||
        TargetPlatform.macOS ||
        TargetPlatform.windows => true,
        _ => false,
      };
      final focus = desktop && returnFocus?.context != null
          ? returnFocus!
          : _screenFocus;
      focus.requestFocus();
    }
    if (_readingMode) _scheduleReaderControlsHide();
  }

  KeyEventResult _onFindKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final editing = _findController.value;
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter) ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        editing.isComposingRangeValid && !editing.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    _stepFind(keyboard.isShiftPressed ? -1 : 1);
    return KeyEventResult.handled;
  }

  Widget _findBar() => DocumentSearchBar(
    controller: _findController,
    focusNode: _findFocus,
    onChanged: (_) => _scheduleFind(),
    onUnfocus: _screenFocus.requestFocus,
    onNext: () => _stepFind(1),
    onPrevious: () => _stepFind(-1),
    onClose: _closeFind,
    current: _matches.isEmpty ? 0 : _matchIndex + 1,
    total: _matches.length,
    searching: _finding,
  );

  void _scheduleFind() {
    _findTimer?.cancel();
    final revision = ++_findRevision;
    final query = _findController.text.trim();
    if (_matches.isNotEmpty || _finding != query.isNotEmpty || query.isEmpty) {
      _contentController.match = null;
      setState(() {
        _matches = const [];
        _matchIndex = 0;
        _finding = query.isNotEmpty;
        if (query.isEmpty) _fullPreviewSnapshot = null;
      });
    }
    if (query.isNotEmpty) {
      _findTimer = Timer(const Duration(milliseconds: 180), () {
        _findTimer = null;
        unawaited(_runFind(query, revision));
      });
    }
  }

  Future<void> _runFind(String query, int revision) async {
    final target = _findTarget;
    if (_stored == null || target == null) return;
    final document = switch (target) {
      _FindTarget.editor => _draft,
      _FindTarget.preview => _renderedDocument(_draft),
      _FindTarget.reader => _readerDocument,
    };
    final matches = await findInDocument(
      query: query,
      content: document.content,
      source: target == _FindTarget.editor,
      markdown: document.isMarkdown,
      isCurrent: () => mounted && revision == _findRevision,
    );
    if (!mounted || revision != _findRevision || _stored == null) return;
    setState(() {
      _matches = matches;
      _finding = false;
      if (target == _FindTarget.preview) _fullPreviewSnapshot = document;
    });
    _revealMatch();
  }

  void _stepFind(int delta) {
    if (_findTimer?.isActive == true) {
      _findTimer!.cancel();
      _findTimer = null;
      unawaited(_runFind(_findController.text.trim(), _findRevision));
      return;
    }
    if (_matches.isEmpty) return;
    setState(() => _matchIndex = (_matchIndex + delta) % _matches.length);
    _revealMatch();
  }

  void _revealMatch() {
    final match = _activeMatch;
    final target = _findTarget;
    if (match == null || target == null) return;
    switch (target) {
      case _FindTarget.editor:
        _selectSourceMatch(match);
      case _FindTarget.reader:
        if (!_itemScrollController.isAttached) return;
        // Cancel any animated chapter or speech jump before the same key
        // could appear in both of the positioned list's viewports.
        _itemScrollController.jumpTo(index: match.chunk, alignment: .18);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _revealSearchLine(match),
        );
      case _FindTarget.preview:
        // The preview may just have switched from one chapter to the full
        // draft. Wait for its list to accept the new item count.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              _findTarget != target ||
              match != _activeMatch ||
              !_previewScroll.isAttached) {
            return;
          }
          _previewScroll.jumpTo(index: match.chunk, alignment: .08);
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _revealSearchLine(match),
          );
        });
    }
  }

  void _revealSearchLine(DocumentMatch match) {
    if (!mounted || match != _activeMatch) return;
    final line = _findLineKey.currentContext;
    final render = line?.findRenderObject();
    if (line == null || render == null) return;
    final box = render is RenderParagraph
        ? render
              .getBoxesForSelection(
                TextSelection(baseOffset: match.start, extentOffset: match.end),
              )
              .firstOrNull
              ?.toRect()
        : MarkdownSearchHighlight.revealFirstBox(render);
    if (box == null) {
      unawaited(Scrollable.ensureVisible(line, alignment: .22));
      return;
    }
    final position = Scrollable.of(line).position;
    final offset = RenderAbstractViewport.of(render)
        .getOffsetToReveal(render, .22, rect: box)
        .offset;
    position.jumpTo(
      offset.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _selectSourceMatch(DocumentMatch match) {
    var offset = _sectionPrefix.length;
    if (_sectioned &&
        (match.start < offset ||
            match.end > offset + _contentController.text.length)) {
      final content = _fullContent;
      final sections = editableSectionsOf(content);
      final index = sections.indexWhere(
        (section) => match.start >= section.start && match.start < section.end,
      );
      if (index < 0) return;
      setState(() {
        _configureSections(content, index: index, sections: sections);
        _replaceEditorText(_sectionText(content));
      });
      offset = _sectionPrefix.length;
    }
    final selection = TextSelection(
      baseOffset: match.start - offset,
      extentOffset: (match.end - offset).clamp(
        0,
        _contentController.text.length,
      ),
    );
    _contentController.match = selection;
    _contentController.selection = selection;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activeMatch != match) return;
      _editableTextIn(_editorFieldKey.currentContext as Element?)
          ?.bringIntoView(selection.base);
    });
  }

  EditableTextState? _editableTextIn(Element? element) {
    if (element == null) return null;
    if (element is StatefulElement && element.state is EditableTextState) {
      return element.state as EditableTextState;
    }
    EditableTextState? field;
    element.visitChildren((child) => field ??= _editableTextIn(child));
    return field;
  }

  Map<ShortcutActivator, VoidCallback> get _documentShortcuts => {
    primaryShortcut(LogicalKeyboardKey.keyF): _openFind,
    if (_findTarget != null) ...{
      const SingleActivator(LogicalKeyboardKey.f3): () => _stepFind(1),
      const SingleActivator(LogicalKeyboardKey.f3, shift: true): () =>
          _stepFind(-1),
      const SingleActivator(LogicalKeyboardKey.escape): _closeFind,
    } else if (_readingMode) ...{
      const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
          _exitReadingMode,
      primaryShortcut(LogicalKeyboardKey.keyB): _addBookmarkHere,
      primaryShortcut(LogicalKeyboardKey.keyB, shift: true):
          _openBookmarksSheet,
      const SingleActivator(LogicalKeyboardKey.f4, includeRepeats: false):
          _showReaderControls,
      primaryShortcut(LogicalKeyboardKey.keyL): _openListenSheet,
      primaryShortcut(LogicalKeyboardKey.comma): _openSpeechSettings,
    },
    if (!_readingMode)
      primaryShortcut(LogicalKeyboardKey.comma): _openReaderSettings,
    primaryShortcut(LogicalKeyboardKey.enter): _readingMode
        ? _exitReadingMode
        : _enterReadingMode,
    if (!_readingMode)
      primaryShortcut(LogicalKeyboardKey.keyS): () {
        if (_dirty.value) unawaited(_save());
      },
  };

  /// Extra bottom room the editor/preview leave for the floating
  /// batch card: its measured height plus its offset from the
  /// bottom, so the end of the text scrolls clear of it. Zero while
  /// no batch shows, and while the keyboard is up (the card steps
  /// aside for it).
  double _batchCardClearance(BuildContext context) =>
      _batchCardHeight <= 0 || MediaQuery.viewInsetsOf(context).bottom > 0
      ? 0
      : _batchCardHeight + 44;

  Widget _editorScaffold(BuildContext context) {
    return Scaffold(
      appBar: _editorAppBar(context),
      // The batch card floats over the editor too, so a batch started
      // in the library stays reachable while writing; it steps aside
      // for the keyboard, and reading mode never shows it at all.
      body: Stack(
        children: [
          Positioned.fill(child: _editorBody(context)),
          if (MediaQuery.viewInsetsOf(context).bottom == 0)
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 44,
              child: Align(
                alignment: Alignment.bottomCenter,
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
        ],
      ),
    );
  }

  Widget _editorBody(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        // Dry, compact chrome (Elias's call after the floating 3.0
        // stack): formatting tools, the section row and the mobile
        // edit/preview tabs are plain rows on the surface, split by
        // hairlines — no floating card, no margins eating the text.
        final chromeRows = <Widget>[
          if (wide || !_showPreview)
            _editorToolbar(context, includeMarkdownTools: _stored!.isMarkdown),
          if (_sectioned) _sectionBar(context),
          if (!wide) _mobileTabs(context),
        ];
        return Column(
          children: [
            if (chromeRows.isNotEmpty)
              DecoratedBox(
                key: const ValueKey('editor-chrome'),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                // Rows come and go (preview hides the tools on
                // mobile); resizing smoothly keeps the text below
                // from jumping. The child itself is never duplicated,
                // so the field's focus and scroll state are untouched.
                child: AnimatedSize(
                  duration: context.motionDuration(SepiaMotion.standard),
                  curve: SepiaMotion.curve,
                  alignment: Alignment.topCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < chromeRows.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        chromeRows[i],
                      ],
                    ],
                  ),
                ),
              ),
            Expanded(
              child: wide
                  ? _wideEditor(context)
                  : SepiaSwitcher(
                      child: KeyedSubtree(
                        key: ValueKey(_showPreview ? 'preview' : 'edit'),
                        child: _showPreview
                            ? _preview(context)
                            : _editor(context),
                      ),
                    ),
            ),
            _statusBar(context),
          ],
        );
      },
    );
  }

  /// The editor's header is dry and compact — a plain surface bar
  /// with a hairline under it, in the pre-3.0 spirit, keeping the
  /// modern tokens (40 px buttons, discreet switch animation). The
  /// floating card stack read as a menu hovering over the writing;
  /// the library and reading keep theirs. Searching swaps the bar's
  /// contents for the find bar in the same height.
  PreferredSizeWidget _editorAppBar(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 620;
    final scheme = Theme.of(context).colorScheme;
    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 52,
      titleSpacing: 0,
      shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      title: SizedBox(
        key: const ValueKey('editor-toolbar'),
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: SepiaSwitcher(
            child: _findTarget == null
                ? KeyedSubtree(
                    key: const ValueKey('editor-bar-normal'),
                    child: Row(
                      children: [
                        SepiaTopBarButton(
                          tooltip: context.l10n.backToLibrary,
                          onPressed: _close,
                          icon: Icons.arrow_back_rounded,
                        ),
                        const SizedBox(width: 4),
                        Expanded(child: _title(context)),
                        SepiaTopBarButton(
                          tooltip: _findTooltip,
                          onPressed: _toggleFind,
                          icon: Icons.search_rounded,
                        ),
                        if (wide)
                          ValueListenableBuilder<bool>(
                            valueListenable: _dirty,
                            builder: (context, dirty, _) => AnimatedSwitcher(
                              duration: context.motionDuration(
                                SepiaMotion.standard,
                              ),
                              child: _reportedSaveFailure
                                  ? SepiaTopBarButton(
                                      key: const ValueKey('save-failed'),
                                      tooltip: context.l10n.saveFailed,
                                      icon: Icons.error_outline_rounded,
                                      onPressed: _save,
                                    )
                                  : dirty
                                  ? const Padding(
                                      key: ValueKey('saving'),
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    )
                                  : Padding(
                                      key: const ValueKey('saved'),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: Icon(
                                        Icons.cloud_done_outlined,
                                        size: 20,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                            ),
                          ),
                        if (!wide)
                          Builder(
                            builder: (context) => SepiaTopBarButton(
                              tooltip: context.l10n.adjustments,
                              icon: Icons.more_vert_rounded,
                              onPressed: () async {
                                final value = await showSheetChoices<String>(
                                  context: context,
                                  title: context.l10n.adjustments,
                                  choices: [
                                    SheetChoice(
                                      value: 'reader-settings',
                                      label: context.l10n.readingSettings,
                                      icon: Icons.text_fields_rounded,
                                    ),
                                    if (_sectionable)
                                      SheetChoice(
                                        value: 'chapter-separator',
                                        label:
                                            context.l10n.chapterSeparatorToggle,
                                        icon:
                                            widget
                                                .controller
                                                .settings
                                                .sectionedEditing
                                            ? Icons.toggle_on_rounded
                                            : Icons.toggle_off_rounded,
                                      ),
                                    SheetChoice(
                                      value: 'export',
                                      label: context.l10n.exportLabel,
                                      icon: Icons.download_rounded,
                                    ),
                                  ],
                                );
                                if (!mounted) return;
                                switch (value) {
                                  case 'reader-settings':
                                    _openReaderSettings();
                                  case 'export':
                                    await _export();
                                  case 'chapter-separator':
                                    await _toggleChapterSeparator();
                                }
                              },
                            ),
                          )
                        else ...[
                          SepiaTopBarButton(
                            tooltip: context.l10n.readingSettings,
                            onPressed: _openReaderSettings,
                            icon: Icons.text_fields_rounded,
                          ),
                          if (_sectionable)
                            SepiaTopBarButton(
                              tooltip: context.l10n.chapterSeparatorToggle,
                              onPressed: _toggleChapterSeparator,
                              icon: widget.controller.settings.sectionedEditing
                                  ? Icons.toggle_on_rounded
                                  : Icons.toggle_off_rounded,
                            ),
                          SepiaTopBarButton(
                            tooltip: context.l10n.exportLabel,
                            onPressed: _export,
                            icon: Icons.download_rounded,
                          ),
                        ],
                        const SizedBox(width: 4),
                        if (!wide)
                          IconButton.filledTonal(
                            tooltip: context.l10n.readingMode,
                            onPressed: _enterReadingMode,
                            iconSize: SepiaTopBar.iconSize,
                            style: IconButton.styleFrom(
                              fixedSize: const Size.square(
                                SepiaTopBar.buttonSize,
                              ),
                              minimumSize: const Size.square(
                                SepiaTopBar.buttonSize,
                              ),
                              maximumSize: const Size.square(
                                SepiaTopBar.buttonSize,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                            ),
                            icon: const Icon(Icons.menu_book_rounded),
                          )
                        else
                          FilledButton.tonalIcon(
                            onPressed: _enterReadingMode,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(
                                0,
                                SepiaTopBar.buttonSize,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(Icons.menu_book_rounded),
                            label: Text(context.l10n.readingMode),
                          ),
                      ],
                    ),
                  )
                : KeyedSubtree(
                    key: const ValueKey('editor-bar-search'),
                    child: _findBar(),
                  ),
          ),
        ),
      ),
    );
  }

  /// Row shown while a long document is being edited a section at a time.
  Widget _sectionBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final section = _editSections[_editSectionIndex];
    final label = section.title == '…'
        ? context.l10n.editSectionPart('1')
        : RegExp(r'^\d+$').hasMatch(section.title)
        ? context.l10n.editSectionPart(section.title)
        : section.title;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      child: Row(
        children: [
          Tooltip(
            message: context.l10n.editSectionHint,
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 6),
            child: Icon(
              Icons.auto_stories_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          Text(
            context.l10n.editSectionPosition(
              _editSectionIndex + 1,
              _editSections.length,
            ),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          IconButton(
            tooltip: context.l10n.editSectionPrevious,
            visualDensity: VisualDensity.compact,
            onPressed: _editSectionIndex > 0
                ? () => _openSection(_editSectionIndex - 1)
                : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          IconButton(
            tooltip: context.l10n.editSectionNext,
            visualDensity: VisualDensity.compact,
            onPressed: _editSectionIndex < _editSections.length - 1
                ? () => _openSection(_editSectionIndex + 1)
                : null,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
          Builder(
            builder: (context) => IconButton(
              tooltip: context.l10n.editSectionChoose,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.list_rounded),
              onPressed: () async {
                final value = await showSheetChoices<int>(
                  context: context,
                  title: context.l10n.editSectionChoose,
                  value: _editSectionIndex,
                  choices: [
                    for (var i = 0; i < _editSections.length; i++)
                      SheetChoice(
                        value: i,
                        label: _editSections[i].title == '…'
                            ? context.l10n.editSectionPart('1')
                            : RegExp(r'^\d+$').hasMatch(_editSections[i].title)
                            ? context.l10n.editSectionPart(
                                _editSections[i].title,
                              )
                            : _editSections[i].title,
                      ),
                    SheetChoice(
                      value: -1,
                      label: context.l10n.editWholeDocument,
                      icon: Icons.notes_rounded,
                    ),
                  ],
                );
                if (!mounted) return;
                if (value == -1) {
                  await _toggleChapterSeparator();
                } else if (value != null) {
                  await _openSection(value);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _title(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium
        ?.copyWith(fontWeight: FontWeight.w700);
    if (!_editingTitle) {
      return InkWell(
        onTap: () {
          setState(() => _editingTitle = true);
          _titleFocus.requestFocus();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Tooltip(
            message: context.l10n.rename,
            child: Text(
              _titleController.text.trim().isEmpty
                  ? context.l10n.untitled
                  : _titleController.text,
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
    }
    return TextField(
      controller: _titleController,
      focusNode: _titleFocus,
      style: style,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => setState(() => _editingTitle = false),
      decoration: const InputDecoration(
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      ),
    );
  }

  // Pane headers are just quiet labels on the page — no band of
  // their own; the divider between the panes already says where one
  // side ends.
  Widget _paneHeader(BuildContext context, String label, {Widget? trailing}) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          const SizedBox(width: 20),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                letterSpacing: 1.2,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  Widget _wideEditor(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          children: [
            _paneHeader(context, context.l10n.editorLabel),
            Expanded(child: _editor(context)),
          ],
        ),
      ),
      const VerticalDivider(width: 1),
      Expanded(
        child: Column(
          children: [
            _paneHeader(
              context,
              context.l10n.readingLabel,
              trailing: IconButton(
                tooltip: context.l10n.documentSearch,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                onPressed: () => _toggleFind(target: _FindTarget.preview),
                icon: const Icon(Icons.search_rounded, size: 18),
              ),
            ),
            Expanded(child: _preview(context)),
          ],
        ),
      ),
    ],
  );

  Widget _editor(BuildContext context) => CallbackShortcuts(
    bindings: {
      if (_stored!.isMarkdown) ...{
        primaryShortcut(LogicalKeyboardKey.keyB): () =>
            _wrap('**', '**', context.l10n.textPlaceholder),
        primaryShortcut(LogicalKeyboardKey.keyI): () =>
            _wrap('_', '_', context.l10n.textPlaceholder),
      },
    },
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Listener(
        onPointerDown: _onEditorPointerDown,
        onPointerMove: _onEditorPointerMove,
        onPointerUp: _onEditorPointerUp,
        onPointerCancel: _onEditorPointerCancel,
        child: Builder(
          key: _editorFieldKey,
          builder: (context) => TextField(
            focusNode: _editorFocus,
            canRequestFocus: _editorCanRequestFocus,
            controller: _contentController,
            undoController: _undoController,
            expands: true,
            maxLines: null,
            minLines: null,
            keyboardType: TextInputType.multiline,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 15.5,
              height: 1.65,
            ),
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              contentPadding: EdgeInsets.fromLTRB(
                24,
                24,
                24,
                24 + _batchCardClearance(context),
              ),
              hintText: context.l10n.startWriting,
            ),
          ),
        ),
      ),
    ),
  );

  // Renders from the debounced text so a live preview does not parse Markdown
  // on every keystroke. Finding across chapters temporarily shows the full draft.
  Widget _preview(BuildContext context) => Focus(
    focusNode: _previewFocus,
    child: !_previewReady
        ? const Center(child: CircularProgressIndicator.adaptive())
        : ValueListenableBuilder<String>(
            valueListenable: _previewContent,
            builder: (context, content, _) {
              final finding = _findTarget == _FindTarget.preview;
              return DocumentView(
                document: finding && _fullPreviewSnapshot != null
                    ? _fullPreviewSnapshot!
                    : _renderedDocument(_stored!.copyWith(content: content)),
                settings: widget.controller.settings,
                itemScrollController: _previewScroll,
                searchMatch: finding ? _activeMatch : null,
                searchLineKey: finding ? _findLineKey : null,
                // Same compensating room as the editor field, over
                // DocumentView's default padding.
                padding: EdgeInsets.fromLTRB(
                  28,
                  44,
                  28,
                  44 + _batchCardClearance(context),
                ),
              );
            },
          ),
  );

  Widget _mobileTabs(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
    child: SegmentedButton<bool>(
      showSelectedIcon: false,
      style: const ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, 36)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      segments: [
        ButtonSegment(
          value: false,
          label: Text(context.l10n.edit),
          icon: const Icon(Icons.edit_outlined),
        ),
        ButtonSegment(
          value: true,
          label: Text(context.l10n.preview),
          icon: const Icon(Icons.visibility_outlined),
        ),
      ],
      selected: {_showPreview},
      onSelectionChanged: (value) {
        FocusScope.of(context).unfocus();
        final showPreview = value.first;
        if (_findTarget != null) {
          _closeFind(restoreFocus: false);
          _screenFocus.requestFocus();
        }
        if (showPreview) _previewContent.value = _contentController.text;
        setState(() => _showPreview = showPreview);
      },
    ),
  );

  // Listens to the undo controller directly instead of calling setState on
  // every text change: only the two undo/redo buttons depend on it.
  Widget _editorToolbar(
    BuildContext context, {
    required bool includeMarkdownTools,
  }) => ValueListenableBuilder<UndoHistoryValue>(
    valueListenable: _undoController,
    builder: (context, history, _) =>
        _editorToolbarBody(context, history, includeMarkdownTools),
  );

  Widget _editorToolbarBody(
    BuildContext context,
    UndoHistoryValue history,
    bool includeMarkdownTools,
  ) {
    final actions = <({String label, IconData icon, VoidCallback? onTap})>[
      (
        label: context.l10n.undoSession,
        icon: Icons.undo_rounded,
        onTap: history.canUndo ? _undoController.undo : null,
      ),
      (
        label: context.l10n.redoSession,
        icon: Icons.redo_rounded,
        onTap: history.canRedo ? _undoController.redo : null,
      ),
      if (includeMarkdownTools) ...[
        (
          label: context.l10n.heading,
          icon: Icons.title_rounded,
          onTap: () => _linePrefix('## '),
        ),
        (
          label: context.l10n.bold,
          icon: Icons.format_bold_rounded,
          onTap: () => _wrap('**', '**', context.l10n.textPlaceholder),
        ),
        (
          label: context.l10n.italic,
          icon: Icons.format_italic_rounded,
          onTap: () => _wrap('_', '_', context.l10n.textPlaceholder),
        ),
        (
          label: context.l10n.quote,
          icon: Icons.format_quote_rounded,
          onTap: () => _linePrefix('> '),
        ),
        (
          label: context.l10n.list,
          icon: Icons.format_list_bulleted_rounded,
          onTap: () => _linePrefix('- '),
        ),
        (
          label: context.l10n.code,
          icon: Icons.code_rounded,
          onTap: () => _wrap('`', '`', context.l10n.codePlaceholder),
        ),
        (
          label: context.l10n.link,
          icon: Icons.link_rounded,
          onTap: () => _wrap('[', '](https://)', context.l10n.textPlaceholder),
        ),
        (
          label: context.l10n.horizontalRule,
          icon: Icons.horizontal_rule_rounded,
          onTap: () => _insertBlock('---'),
        ),
      ],
    ];
    return SizedBox(
      height: 44,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        scrollDirection: Axis.horizontal,
        itemCount: actions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 2),
        // Plain compact buttons on the surface — the outlined pills
        // were part of the floating-card look.
        itemBuilder: (context, index) => IconButton(
          tooltip: actions[index].label,
          onPressed: actions[index].onTap,
          icon: Icon(actions[index].icon, size: 19),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
        ),
      ),
    );
  }

  /// The counters sit in a dry strip under a hairline, like the rest
  /// of the editor chrome — no floating card. The bottom padding
  /// keeps the gesture area clear; with the keyboard up the inset
  /// takes over and it is just breathing room.
  Widget _statusBar(BuildContext context) => DecoratedBox(
    key: const ValueKey('editor-status-bar'),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(
        top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        5,
        16,
        5 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ValueListenableBuilder<({int words, int minutes})>(
        valueListenable: _stats,
        builder: (context, stats, _) => Row(
          children: [
            if (MediaQuery.sizeOf(context).width < 620)
              Expanded(
                child: Text(
                  '${context.l10n.wordCount(stats.words)} · '
                  '${context.l10n.readingMinutes(stats.minutes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              )
            else ...[
              Text(
                context.l10n.wordCount(stats.words),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(width: 16),
              Text(
                context.l10n.readingMinutes(stats.minutes),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const Spacer(),
            ],
            const SizedBox(width: 12),
            Text(
              '.${_stored?.extension ?? 'md'}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    ),
  );

  // Prose paints the reader's paper into the header bar; code and source
  // keep the app's theme there.
  HeaderColors? _readerPaper(BuildContext context) =>
      DocumentView.rendersAsProse(_readerDocument, asSource: _showMarkupSource)
      ? readerPaperFor(
          widget.controller.settings,
          Theme.of(context).colorScheme,
        )
      : null;

  Widget _readerOnly(BuildContext context) => DesktopReaderHeader(
    paper: _readerPaper(context),
    child: _readerScaffold(context),
  );

  Widget _readerScaffold(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 620;
        final safeTop = MediaQuery.paddingOf(context).top;
        final settings = widget.controller.settings;
        final bookmarks = widget.controller.bookmarksForDocument(
          widget.documentId,
        );
        final bookmarksByChunk = <int, List<ReadingBookmark>>{};
        for (final bookmark in bookmarks) {
          (bookmarksByChunk[bookmark.chunkIndex] ??= []).add(bookmark);
        }
        final searching = _findTarget == _FindTarget.reader;
        return Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onReaderScroll,
                child: DocumentView(
                  document: _readerDocument,
                  asSource: _showMarkupSource,
                  settings: settings,
                  itemScrollController: _itemScrollController,
                  itemPositionsListener: _itemPositionsListener,
                  searchMatch: searching ? _activeMatch : null,
                  searchLineKey: searching ? _findLineKey : null,
                  onAskAiAboutSelection: _askAiAboutSelection,
                  padding: EdgeInsets.fromLTRB(
                    compact ? 20 : 28,
                    safeTop + (compact ? 64 : 72),
                    compact ? 20 : 28,
                    compact ? 48 : 64,
                  ),
                ),
              ),
            ),
            if (bookmarks.isNotEmpty)
              Positioned.fill(
                child: ValueListenableBuilder<Iterable<ItemPosition>>(
                  valueListenable: _itemPositionsListener.itemPositions,
                  builder: (context, positions, _) {
                    // itemLeadingEdge is already a fraction of the viewport
                    // (0 = aligned with its top edge), reported from the
                    // list's real, currently-realized layout — not an
                    // extrapolated maxScrollExtent — so this position is
                    // exact for every visible chunk, and simply absent for
                    // chunks that are not currently on screen.
                    final viewportHeight = constraints.maxHeight;
                    return Stack(
                      children: [
                        for (final position in positions)
                          for (final bookmark
                              in bookmarksByChunk[position.index] ??
                                  const <ReadingBookmark>[])
                            _bookmarkMarker(
                              context,
                              bookmark,
                              position,
                              compact,
                              viewportHeight,
                            ),
                      ],
                    );
                  },
                ),
              ),
            // Only this subtree listens to the chrome's visibility, so
            // showing and hiding the controls no longer rebuilds the
            // document underneath them.
            ValueListenableBuilder<bool>(
              valueListenable: _readerControls,
              child: searching
                  ? Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Material(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLow,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              SepiaRadii.large,
                            ),
                            side: BorderSide(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: _findBar(),
                        ),
                      ),
                    )
                  : _readerActions(
                      context,
                      compact: compact,
                      availableWidth:
                          constraints.maxWidth - (compact ? 20 : 32),
                    ),
              builder: (context, visible, controls) => Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: safeTop + 52,
                    child: IgnorePointer(
                      ignoring: visible,
                      child: MouseRegion(
                        onEnter: (_) => _showReaderControls(),
                        child: GestureDetector(
                          key: const ValueKey('reader-controls-reveal-area'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _showReaderControls,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: safeTop + (compact ? 7 : 12),
                    left: compact ? 10 : 16,
                    right: compact ? 10 : 16,
                    child: AnimatedSlide(
                      duration: context.motionDuration(SepiaMotion.standard),
                      curve: SepiaMotion.curve,
                      offset: visible ? Offset.zero : const Offset(0, -.7),
                      child: AnimatedOpacity(
                        key: const ValueKey('reader-controls'),
                        duration: context.motionDuration(SepiaMotion.fast),
                        opacity: visible ? 1 : 0,
                        child: ExcludeFocus(
                          excluding: !visible,
                          child: IgnorePointer(
                            ignoring: !visible,
                            child: controls,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // The player bar listens to the speech controller directly, so
            // moving from one sentence to the next redraws the bar and
            // nothing else.
            if (_tts case final speech?)
              ListenableBuilder(
                listenable: speech,
                builder: (context, _) => Positioned(
                  left: 0,
                  right: 0,
                  bottom: compact ? 0 : 12,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: SepiaSwitcher(
                        slideOffset: const Offset(0, .18),
                        child: speech.isActive
                            ? KeyedSubtree(
                                key: const ValueKey('tts-player'),
                                child: _playerBar(context, compact),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('tts-player-hidden'),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  /// Speed and pitch of the reading in progress. The voice itself is
  /// chosen in the app settings, as in 2.6.
  Future<void> _openSpeechSettings() async {
    final speech = _tts;
    if (speech == null || !speech.canChangePlayback) return;
    final applied = await showAppSheet<bool>(
      context: context,
      builder: (_) => SpeechSettingsSheet(
        controller: widget.controller,
        supportsPitch: speech.supportsPitch,
      ),
    );
    if (applied != true || !mounted || !identical(speech, _tts)) return;
    final settings = widget.controller.settings;
    final voice = _effectiveVoice;
    await speech.reconfigure(
      voiceId:
          voice.systemVoice ??
          (settings.ttsVoiceId.isEmpty ? null : settings.ttsVoiceId),
      rate: settings.ttsRate,
      pitch: settings.ttsPitch,
    );
  }

  /// Playback controls, pinned to the bottom while something is being read.
  ///
  /// Deliberately outside the auto-hiding reader chrome: the controls that
  /// hide are the ones you only need between passages, and this is the one
  /// you reach for mid-sentence.
  Widget _playerBar(BuildContext context, bool compact) {
    final controller = _tts!;
    final scheme = Theme.of(context).colorScheme;
    final preparing = controller.state == TtsPlaybackState.preparing;
    final canControl = controller.canChangePlayback;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        // The standard card radius; flush to the bottom edge when compact,
        // so only the top corners round there.
        borderRadius: compact
            ? const BorderRadius.vertical(
                top: Radius.circular(SepiaRadii.large),
              )
            : BorderRadius.circular(SepiaRadii.large),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: preparing ? null : controller.progress,
              minHeight: 2,
              backgroundColor: scheme.surfaceContainerLow,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      controller.sectionTitle ?? context.l10n.ttsWholeDocument,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.ttsSpeechSettings,
                    onPressed: canControl ? _openSpeechSettings : null,
                    icon: const Icon(Icons.tune_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 8 : 16,
                0,
                compact ? 4 : 12,
                4,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      preparing
                          ? context.l10n.ttsPreparing
                          : context.l10n.ttsProgress(
                              controller.pieceIndex + 1,
                              controller.pieceCount,
                            ),
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.ttsPrevious,
                    visualDensity: VisualDensity.compact,
                    onPressed: canControl ? () => controller.skip(-1) : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  IconButton.filled(
                    tooltip: controller.isPlaying
                        ? context.l10n.ttsPause
                        : context.l10n.ttsResume,
                    onPressed: !canControl
                        ? null
                        : controller.isPlaying
                        ? controller.pause
                        : controller.resume,
                    icon: SepiaSwitcher(
                      duration: SepiaMotion.fast,
                      slideOffset: Offset.zero,
                      scaleBegin: .8,
                      child: Icon(
                        controller.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey(controller.isPlaying),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.ttsNext,
                    visualDensity: VisualDensity.compact,
                    onPressed: canControl ? () => controller.skip(1) : null,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                  IconButton(
                    tooltip: context.l10n.ttsStop,
                    visualDensity: VisualDensity.compact,
                    onPressed: controller.release,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _readerActions(
    BuildContext context, {
    required bool compact,
    required double availableWidth,
  }) {
    final l10n = context.l10n;
    final showListen = widget.controller.settings.ttsEnabled;
    // Priority order, most important first. When the bar truly does
    // not fit, actions fold into the overflow sheet from the end of
    // this list: settings first, then AI, listen and chapters. The
    // bookmark actions never fold.
    final prioritized = <SheetChoice<VoidCallback>>[
      SheetChoice(
        value: _addBookmarkHere,
        label: l10n.addBookmark,
        icon: Icons.bookmark_add_rounded,
      ),
      SheetChoice(
        value: _openBookmarksSheet,
        label: l10n.bookmarks,
        icon: Icons.bookmark_rounded,
      ),
      SheetChoice(
        value: _openChapterNavigation,
        label: l10n.chapterNavigation,
        icon: Icons.table_rows_rounded,
      ),
      if (showListen)
        SheetChoice(
          value: _openListenSheet,
          label: l10n.ttsListen,
          icon: Icons.headphones_rounded,
        ),
      SheetChoice(
        value: _openAiSummary,
        label: l10n.aiButton,
        icon: Icons.auto_awesome_rounded,
      ),
      SheetChoice(
        value: _openReaderSettings,
        label: l10n.adjustments,
        icon: Icons.text_fields_rounded,
      ),
      if (documentKindOf(_stored!.extension) == DocumentKind.markup)
        SheetChoice(
          value: _toggleMarkupSource,
          label: _showMarkupSource ? l10n.viewerPreview : l10n.viewerSource,
          icon: _showMarkupSource ? Icons.article_rounded : Icons.code_rounded,
        ),
    ];
    // Same size as the editor's AppBar buttons: a 48 px target with a
    // 24 px icon, compact or not. Buttons never shrink to fit; when
    // they do not fit, the least important fold instead. The fit is
    // exact arithmetic on the real sizes — no inflated budget that
    // groups actions the bar could have shown. Back, find and exit
    // are fixed; the overflow button itself takes a slot when used.
    const buttonSize = 48.0;
    final gap = compact ? 0.0 : 8.0;
    const minSpacer = 4.0;
    bool fits(int buttons) =>
        buttons * buttonSize + (buttons - 2) * gap + minSpacer <=
        availableWidth;
    var visibleCount = prioritized.length;
    if (!fits(3 + visibleCount)) {
      // Something folds, so the overflow button takes a slot too.
      while (visibleCount > 2 && !fits(3 + visibleCount + 1)) {
        visibleCount--;
      }
    }
    final visible = prioritized.take(visibleCount).toList();
    final folded = prioritized.skip(visibleCount).toList();
    // Extreme slivers (below ~308 px of screen) cannot hold even the
    // floor of back, find, both bookmarks, overflow and exit at full
    // size. There find folds into the sheet too — buttons still never
    // shrink, and bookmarks still never fold.
    final foldFind = folded.isNotEmpty && !fits(3 + visibleCount + 1);
    if (foldFind) {
      folded.insert(
        0,
        SheetChoice(
          value: _toggleFind,
          label: _findTooltip,
          icon: Icons.search_rounded,
        ),
      );
    }
    Widget button(String tooltip, IconData icon, VoidCallback onPressed) =>
        _readerButton(tooltip, icon, onPressed);
    final right = <Widget>[
      for (final action in visible)
        button(action.label, action.icon!, action.value),
      if (folded.isNotEmpty)
        button(l10n.actionsLabel, Icons.more_horiz_rounded, () async {
          final action = await showSheetChoices<VoidCallback>(
            context: context,
            title: l10n.actionsLabel,
            choices: folded,
          );
          if (mounted) action?.call();
        }),
      button(l10n.exitReadingMode, Icons.edit_rounded, _exitReadingMode),
    ];
    return Row(
      children: [
        button(l10n.backToLibrary, Icons.arrow_back_rounded, _close),
        if (!foldFind) ...[
          SizedBox(width: gap),
          button(_findTooltip, Icons.search_rounded, _toggleFind),
        ],
        const Spacer(),
        for (var i = 0; i < right.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          right[i],
        ],
      ],
    );
  }

  Widget _readerButton(String tooltip, IconData icon, VoidCallback onPressed) =>
      Material(
        color: Colors.black.withValues(alpha: .32),
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          color: Colors.white,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            fixedSize: const Size.square(48),
          ),
          iconSize: 24,
          icon: Icon(icon),
        ),
      );

  void _toggleMarkupSource() {
    setState(() {
      _showMarkupSource = !_showMarkupSource;
      _activeBookmarkPopupId = null;
    });
  }

  Widget _bookmarkMarker(
    BuildContext context,
    ReadingBookmark bookmark,
    ItemPosition position,
    bool compact,
    double viewportHeight,
  ) {
    final top = position.itemLeadingEdge * viewportHeight;
    final isOpen = _activeBookmarkPopupId == bookmark.id;
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      right: compact ? 6 : 10,
      top: top,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Material(
            color: scheme.primary,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => setState(
                () => _activeBookmarkPopupId = isOpen ? null : bookmark.id,
              ),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  Icons.bookmark_rounded,
                  size: 14,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ),
          if (isOpen)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220, maxHeight: 120),
              child: Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        bookmark.excerpt,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.removeBookmark,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _removeBookmark(bookmark);
                        setState(() => _activeBookmarkPopupId = null);
                      },
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _onReaderScroll(ScrollNotification notification) {
    if (!widget.controller.settings.autoHideReaderControls) return false;
    if (notification is ScrollStartNotification) {
      _readerControlsTimer?.cancel();
    } else if (notification is ScrollUpdateNotification ||
        notification is ScrollEndNotification) {
      _scheduleReaderControlsHide(delay: const Duration(milliseconds: 1650));
    }
    return false;
  }

  void _showReaderControls() {
    if (!_readerControls.value) {
      _readerControls.value = true;
    }
    _scheduleReaderControlsHide();
  }

  void _scheduleReaderControlsHide({
    Duration delay = const Duration(seconds: 4),
  }) {
    _readerControlsTimer?.cancel();
    _lastAutoHide = widget.controller.settings.autoHideReaderControls;
    if (_lastAutoHide != true || _findTarget == _FindTarget.reader) return;
    _readerControlsTimer = Timer(delay, () {
      if (!mounted || !_readingMode || !_readerControls.value) return;
      // A sheet open above the reader (the overflow menu, bookmarks,
      // settings...) holds the bar: hiding it behind the sheet looks
      // broken. Check again shortly instead.
      if (ModalRoute.of(context)?.isCurrent == false) {
        _scheduleReaderControlsHide(delay: const Duration(seconds: 1));
        return;
      }
      _readerControls.value = false;
    });
  }

  void _exitReadingMode() {
    _readerControlsTimer?.cancel();
    _closeFind(restoreFocus: false);
    _screenFocus.requestFocus();
    // Leaving the reader hands the speech backend back: nothing should be
    // speaking over the editor, and nothing should stay loaded for a
    // document the user is no longer reading.
    unawaited(_tts?.release());
    _readerSourceSnapshot = null;
    _readerControls.value = true;
    setState(() => _readingMode = false);
    unawaited(_updateWakeLock());
  }

  void _wrap(String before, String after, String placeholder) {
    final selection = _contentController.selection;
    final valid = selection.isValid;
    final start = valid ? selection.start : _contentController.text.length;
    final end = valid ? selection.end : start;
    final selected = start == end
        ? placeholder
        : _contentController.text.substring(start, end);
    final replacement = '$before$selected$after';
    _contentController.value = _contentController.value.copyWith(
      text: _contentController.text.replaceRange(start, end, replacement),
      selection: TextSelection(
        baseOffset: start + before.length,
        extentOffset: start + before.length + selected.length,
      ),
      composing: TextRange.empty,
    );
  }

  void _linePrefix(String prefix) {
    final selection = _contentController.selection;
    final cursor = selection.isValid
        ? selection.start
        : _contentController.text.length;
    final lineStart =
        _contentController.text.lastIndexOf('\n', cursor > 0 ? cursor - 1 : 0) +
        1;
    _contentController.value = _contentController.value.copyWith(
      text: _contentController.text.replaceRange(lineStart, lineStart, prefix),
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
      composing: TextRange.empty,
    );
  }

  void _insertBlock(String block) {
    final selection = _contentController.selection;
    final start = selection.isValid
        ? selection.start
        : _contentController.text.length;
    final end = selection.isValid ? selection.end : start;
    final insertion = insertMarkdownBlock(
      _contentController.text,
      start: start,
      end: end,
      block: block,
    );
    _contentController.value = _contentController.value.copyWith(
      text: insertion.text,
      selection: TextSelection.collapsed(offset: insertion.cursor),
      composing: TextRange.empty,
    );
  }

  Future<void> _close() async {
    if (_closing || ModalRoute.of(context)?.isCurrent != true) return;
    _closing = true;
    try {
      if (_dirty.value && !await _save()) return;
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_tts?.release());
        Navigator.pop(context);
      }
    } finally {
      _closing = false;
    }
  }

  Future<void> _export() async {
    if (_dirty.value && !await _save()) return;
    if (!mounted || _stored == null) return;
    try {
      final outcome = await exportDocument(_draft);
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

  Future<void> _toggleChapterSeparator() async {
    _closeFind(restoreFocus: false);
    if (_dirty.value && !await _save()) return;
    if (!mounted || _stored == null) return;
    final newValue = !widget.controller.settings.sectionedEditing;
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(sectionedEditing: newValue),
    );
    if (!mounted || _stored == null) return;
    if (newValue != _sectioned) _reshapeEditor(0);
  }

  void _openReaderSettings() => showAppSheet<void>(
    context: context,
    enableDrag: false,
    builder: (_) => ReaderSettingsSheet(controller: widget.controller),
  );
}

/// Keeps the selected match visible while the search field owns keyboard focus.
class _EditorTextController extends TextEditingController {
  _EditorTextController({super.text});

  TextRange? _match;

  set match(TextRange? value) {
    if (_match == value) return;
    _match = value;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final match = _match;
    if (match == null ||
        match.end > text.length ||
        withComposing &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final colors = Theme.of(context).colorScheme;
    return TextSpan(
      style: style,
      children: [
        TextSpan(text: match.textBefore(text)),
        TextSpan(
          text: match.textInside(text),
          style: TextStyle(
            color: colors.onTertiaryContainer,
            backgroundColor: colors.tertiaryContainer,
          ),
        ),
        TextSpan(text: match.textAfter(text)),
      ],
    );
  }
}
