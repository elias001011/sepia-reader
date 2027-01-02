import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../l10n/l10n.dart';
import '../models/document_ai_chat.dart';
import '../models/library_document.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/document_chat.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_summary_engine.dart';
import '../services/ai/summary_generation_manager.dart';
import '../state/app_controller.dart';
import '../widgets/sheet_scaffold.dart';
import 'ai_sheet_support.dart';

/// The saved mini-chat about one document.
///
/// Opening it never calls the AI. Sending a question saves it at once
/// and generates the answer in the background above this window, so
/// closing the window does not cancel it — only the cancel button does.
/// When the assistant says it does not know and asks for more context,
/// its answer carries a button to attach other documents' summaries.
class DocumentAiChatSheet extends StatefulWidget {
  const DocumentAiChatSheet({
    super.key,
    required this.controller,
    required this.documentId,
    this.initialExcerpt,
    this.client,
    this.localEngine,
  });
  final AppController controller;
  final String documentId;

  /// Passage selected in reading mode, attached to the next question.
  final String? initialExcerpt;

  /// Injectable for tests; production builds the real clients.
  final GeminiSummaryClient? client;
  final LocalSummaryEngine? localEngine;

  @override
  State<DocumentAiChatSheet> createState() => _DocumentAiChatSheetState();
}

class _DocumentAiChatSheetState extends State<DocumentAiChatSheet>
    with AiSheetSupport {
  String? _excerpt;
  bool _sending = false;
  final _questionController = TextEditingController();
  final _scrollController = ScrollController();

  /// Whether the view should follow new messages to the end: true on
  /// open and after sending, false once the user scrolls up to read
  /// history (an arriving answer must not yank them back down).
  bool _stickToBottom = true;
  int _seenMessageCount = -1;
  bool _scrollScheduled = false;

  @override
  AppController get aiController => widget.controller;

  @override
  LocalSummaryEngine? get aiLocalEngine => widget.localEngine;

  String get _localeTag =>
      WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();

  @override
  void initState() {
    super.initState();
    _excerpt = widget.initialExcerpt;
    _scrollController.addListener(_onScroll);
    unawaited(loadAiConfig());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _questionController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    _stickToBottom = position.maxScrollExtent - position.pixels < 120;
  }

  /// Jumps to the newest message. A virtualized list only learns its
  /// real extent as the bottom items build, so repeat for a few
  /// frames until the extent stops growing.
  void _scheduleScrollToEnd({int framesLeft = 4}) {
    if (_scrollScheduled || framesLeft <= 0) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.maxScrollExtent > position.pixels) {
        _scrollController.jumpTo(position.maxScrollExtent);
        _scheduleScrollToEnd(framesLeft: framesLeft - 1);
      }
    });
  }

  Future<void> _send(LibraryDocument document) async {
    final config = aiConfig;
    final question = _questionController.text.trim();
    // Never eat the typed question: while an answer is generating (or
    // a send is already in flight) the text stays in the field, and
    // it is only cleared once the question was actually accepted.
    if (config == null ||
        question.isEmpty ||
        !aiReady ||
        _sending ||
        widget.controller.aiChatGeneration.isRunning(document.id)) {
      return;
    }
    final excerpt = _excerpt;
    _stickToBottom = true;
    setState(() => _sending = true);
    try {
      final accepted = await widget.controller.startAiChatQuestion(
        document: document,
        config: config,
        localeTag: _localeTag,
        question: question,
        excerpt: excerpt,
        client: widget.client,
        localEngine: widget.localEngine,
      );
      if (!mounted) return;
      // Refused start (already generating, document gone): keep the
      // typed question and the excerpt instead of eating them.
      if (!accepted) return;
      setState(() => _excerpt = null);
      if (_questionController.text.trim() == question) {
        _questionController.clear();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// The current provider's prompt budget, mirroring the
  /// controller's: Gemini's window, or the local model's chunk.
  int? get _budgetChars {
    final config = aiConfig;
    if (config == null) return null;
    return config.mode == AiSummaryMode.local
        ? aiChatBudgetChars(
            local: true,
            localChunkChars: localSummaryModelById(config.localModelId)
                .chunkChars,
          )
        : aiChatBudgetChars(local: false);
  }

  /// Whether sending the full document could actually fit the
  /// current provider's budget next to the last question and its
  /// passage (the surroundings are discarded on escalation, so
  /// they do not count against it). The escalation button (and a
  /// retry inheriting an escalation) only exists when this holds:
  /// for a document that never fits, the button would just re-run
  /// extraction and ask again.
  bool _escalationPossible(LibraryDocument document) {
    final budget = _budgetChars;
    if (budget == null) return false;
    final last = widget.controller
        .aiChatForDocument(document.id)
        ?.lastUserMessage;
    return aiChatEscalationPossible(
      documentChars: document.content.length,
      budgetChars: budget,
      titleChars: document.title.length,
      questionChars: last?.text.length ?? 0,
      excerptChars: last?.excerpt?.length ?? 0,
    );
  }

  /// Whether the latest answer asked for the full document *for the
  /// last question*: an escalation request left over from an older
  /// question must not turn a retry of a newer one into a full
  /// document send it never asked for.
  bool _lastQuestionNeedsFullDocument(LibraryDocument document) =>
      _lastAnswerAsks(
        document,
        (message) =>
            message.needsFullDocument ||
            parseAiChatAnswer(message.text).needsFullDocument,
      );

  /// Same, for the attach-context request: attaching re-asks the
  /// last question, so the button only belongs on the answer to
  /// that question — on an older answer it re-asked a newer
  /// question that never asked for context.
  bool _lastQuestionNeedsContext(LibraryDocument document) => _lastAnswerAsks(
    document,
    (message) =>
        message.needsContext || parseAiChatAnswer(message.text).needsContext,
  );

  bool _lastAnswerAsks(
    LibraryDocument document,
    bool Function(AiChatMessage message) asks,
  ) {
    final messages =
        widget.controller.aiChatForDocument(document.id)?.messages ??
        const <AiChatMessage>[];
    final lastUserIndex = messages.lastIndexWhere(
      (m) => m.role == AiChatRole.user,
    );
    if (lastUserIndex < 0) return false;
    for (var i = messages.length - 1; i > lastUserIndex; i--) {
      final message = messages[i];
      if (message.role != AiChatRole.assistant) continue;
      return asks(message);
    }
    return false;
  }

  Future<void> _retry(LibraryDocument document) async {
    final config = aiConfig;
    final last = widget.controller
        .aiChatForDocument(document.id)
        ?.lastUserMessage;
    if (config == null || last == null || !aiReady) return;
    _stickToBottom = true;
    await widget.controller.startAiChatQuestion(
      document: document,
      config: config,
      localeTag: _localeTag,
      question: last.text,
      excerpt: last.excerpt,
      retryLastQuestion: true,
      // Retrying a failed/cancelled escalation stays escalated —
      // only when that escalation belongs to this question and the
      // document can still actually be sent whole.
      forceFullDocument:
          _lastQuestionNeedsFullDocument(document) &&
          _escalationPossible(document),
      client: widget.client,
      localEngine: widget.localEngine,
    );
  }

  /// The model said the passage/extracts it received were not
  /// enough: re-ask the last question with the full document,
  /// without appending the question again.
  Future<void> _sendFullDocument(LibraryDocument document) async {
    final config = aiConfig;
    final last = widget.controller
        .aiChatForDocument(document.id)
        ?.lastUserMessage;
    if (config == null || last == null || !aiReady) return;
    _stickToBottom = true;
    await widget.controller.startAiChatQuestion(
      document: document,
      config: config,
      localeTag: _localeTag,
      question: last.text,
      excerpt: last.excerpt,
      retryLastQuestion: true,
      forceFullDocument: true,
      client: widget.client,
      localEngine: widget.localEngine,
    );
  }

  Future<void> _attachContext(LibraryDocument document) async {
    final config = aiConfig;
    if (config == null || !aiReady) return;
    final chosen = await showAppSheet<List<LibraryDocument>>(
      context: context,
      builder: (_) => _AiChatContextPicker(
        controller: widget.controller,
        documentId: document.id,
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    _stickToBottom = true;
    // The outcome is kept by the controller (aiChatAttachPlan), so
    // closing this window while summaries generate does not lose it:
    // build() reads it from there, whenever the window is open.
    await widget.controller.attachAiChatContext(
      document: document,
      config: config,
      localeTag: _localeTag,
      chosen: chosen,
      client: widget.client,
      localEngine: widget.localEngine,
    );
  }

  /// The attach outcome as lines for the window, or null when there
  /// is nothing to report.
  String? _attachNotice(AiChatContextPlan? plan) {
    if (plan == null) return null;
    final l10n = context.l10n;
    final notice = [
      if (plan.attachments.isNotEmpty)
        l10n.aiChatContextAttached(
          plan.attachments.map((a) => a.title).join(', '),
        ),
      if (plan.overBudgetTitles.isNotEmpty)
        l10n.aiChatContextOverBudget(plan.overBudgetTitles.join(', ')),
      if (plan.unavailableTitles.isNotEmpty)
        l10n.aiChatContextUnavailable(plan.unavailableTitles.join(', ')),
    ].join('\n');
    return notice.isEmpty ? null : notice;
  }

  Future<void> _editExcerpt() async {
    final result = await showAppSheet<String>(
      context: context,
      builder: (_) => _ExcerptEntrySheet(initialValue: _excerpt ?? ''),
    );
    if (result != null && mounted) {
      setState(() => _excerpt = result.isEmpty ? null : result);
    }
  }

  Future<void> _deleteChat() async {
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.aiChatDelete,
      message: context.l10n.aiChatDeleteConfirm,
      confirmLabel: context.l10n.aiChatDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.controller.deleteDocumentAiChat(widget.documentId);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.aiChatGeneration,
      ]),
      builder: (context, _) {
        final l10n = context.l10n;
        final document = widget.controller.documentById(widget.documentId);
        final chat = widget.controller.aiChatForDocument(widget.documentId);
        final job = widget.controller.aiChatGeneration.jobFor(
          widget.documentId,
        );
        final generating = job?.state == SummaryGenerationState.running;
        final cancelled = job?.state == SummaryGenerationState.cancelled;
        final jobError = job == null || generating || cancelled
            ? null
            : job.documentChanged
            ? l10n.aiChatDocumentChanged
            : job.failure == null
            ? null
            : aiFailureText(
                job.failure!,
                emptyDocument: context.l10n.aiChatErrorEmptyDocument,
                emptyResult: context.l10n.aiChatErrorGeneric,
              );
        final droppedTitles = widget.controller.aiChatDroppedContextTitles(
          widget.documentId,
        );
        final attachNotice = _attachNotice(
          widget.controller.aiChatAttachPlan(widget.documentId),
        );
        final lastMessage = chat?.messages.lastOrNull;
        final awaitingAnswer =
            lastMessage?.role == AiChatRole.user ||
            lastMessage?.role == AiChatRole.context;
        // Open at the newest message and follow sends/answers while
        // the user is at the end; never yank a reader of the history.
        final messageCount = chat?.messages.length ?? 0;
        if (messageCount != _seenMessageCount) {
          final firstBuild = _seenMessageCount == -1;
          _seenMessageCount = messageCount;
          if (firstBuild || _stickToBottom) _scheduleScrollToEnd();
        }
        AiChatMessage? lastAssistant;
        if (chat != null) {
          for (var i = chat.messages.length - 1; i >= 0; i--) {
            if (chat.messages[i].role == AiChatRole.assistant) {
              lastAssistant = chat.messages[i];
              break;
            }
          }
        }
        // Item builders, not widgets: a long chat builds only the
        // bubbles on screen (Markdown included), not the whole
        // conversation in the frame the sheet opens.
        final items = <Widget Function(BuildContext)>[
          if (document == null)
            (_) => Text(l10n.summaryEmpty)
          else ...[
            if (chat != null && chat.contextAttachments.isNotEmpty)
              (_) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SheetSectionTitle(l10n.aiChatAttachedList),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final attachment in chat.contextAttachments)
                          Chip(
                            avatar: const Icon(
                              Icons.description_outlined,
                              size: 16,
                            ),
                            label: Text(attachment.title),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            if (chat == null || chat.messages.isEmpty)
              (_) => Text(l10n.aiChatEmpty)
            else
              for (final message in chat.messages)
                (context) => _messageBubble(
                  context,
                  document,
                  message,
                  generating: generating,
                  // Escalation re-asks the last question, so its
                  // button only lives on the latest answer: an old
                  // one would escalate whatever was asked since.
                  isLatestAnswer:
                      lastAssistant != null &&
                      identical(message, lastAssistant),
                ),
            if (generating)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        job!.phase == 'summaries'
                            ? l10n.aiChatGeneratingSummaries(
                                job.progressDone + 1 > job.progressTotal
                                    ? job.progressTotal
                                    : job.progressDone + 1,
                                job.progressTotal,
                              )
                            : job.progressTotal > 1
                            ? l10n.aiChatGeneratingPart(
                                job.progressDone + 1 > job.progressTotal
                                    ? job.progressTotal
                                    : job.progressDone + 1,
                                job.progressTotal,
                              )
                            : l10n.aiChatGenerating,
                      ),
                    ),
                    TextButton(
                      onPressed: () => widget.controller.aiChatGeneration
                          .cancel(widget.documentId),
                      child: Text(l10n.aiChatCancel),
                    ),
                  ],
                ),
              ),
            if (jobError != null && jobError.isNotEmpty)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      jobError,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    if (awaitingAnswer && aiReady)
                      TextButton.icon(
                        onPressed: () => _retry(document),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(l10n.aiChatRetry),
                      ),
                  ],
                ),
              ),
            if (cancelled && awaitingAnswer)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.aiChatCancelled),
                    if (aiReady)
                      TextButton.icon(
                        onPressed: () => _retry(document),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(l10n.aiChatRetry),
                      ),
                  ],
                ),
              ),
            if (droppedTitles.isNotEmpty)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.aiChatContextDropped(droppedTitles.join(', ')),
                ),
              ),
            if (attachNotice != null)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(attachNotice),
              ),
            if (aiConfig != null && !aiReady)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l10n.aiChatAiOff),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: configureAi,
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: Text(l10n.summaryConfigureAi),
                    ),
                  ],
                ),
              ),
            if (chat != null && chat.messages.isNotEmpty)
              (_) => Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: generating ? null : _deleteChat,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(l10n.aiChatDelete),
                  ),
                ),
              ),
          ],
        ];
        return SheetScaffold.list(
          title: l10n.aiChatTitle,
          description: document == null
              ? null
              : '${document.title}.${document.extension}',
          footer: document == null
              ? null
              : _composer(context, document, generating: generating),
          scrollController: _scrollController,
          itemCount: items.length,
          itemBuilder: (context, index) => items[index](context),
        );
      },
    );
  }

  Widget _composer(
    BuildContext context,
    LibraryDocument document, {
    required bool generating,
  }) {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_excerpt != null && _excerpt!.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.format_quote_rounded, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _excerpt!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: l10n.aiChatRemoveExcerpt,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _excerpt = null),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: l10n.aiChatAttachExcerpt,
              icon: const Icon(Icons.format_quote_rounded),
              onPressed: aiReady ? _editExcerpt : null,
            ),
            Expanded(
              child: TextField(
                controller: _questionController,
                enabled: aiReady && !generating && !_sending,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: generating || _sending
                    ? null
                    : (_) => _send(document),
                decoration: InputDecoration(
                  hintText: l10n.aiChatHint,
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (MediaQuery.sizeOf(context).width < 380)
              IconButton.filled(
                tooltip: l10n.aiChatSend,
                onPressed: aiReady && !generating && !_sending
                    ? () => _send(document)
                    : null,
                icon: const Icon(Icons.send_rounded, size: 18),
              )
            else
              FilledButton.icon(
                onPressed: aiReady && !generating && !_sending
                    ? () => _send(document)
                    : null,
                icon: const Icon(Icons.send_rounded, size: 18),
                label: Text(l10n.aiChatSend),
              ),
          ],
        ),
      ],
    );
  }

  Widget _messageBubble(
    BuildContext context,
    LibraryDocument document,
    AiChatMessage message, {
    required bool generating,
    bool isLatestAnswer = false,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    if (message.role == AiChatRole.context) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Chip(
            avatar: const Icon(Icons.attach_file_rounded, size: 16),
            label: Text(
              l10n.aiChatContextNote(message.contextTitles.join(', ')),
            ),
            visualDensity: VisualDensity.compact,
          ),
        ),
      );
    }
    final isUser = message.role == AiChatRole.user;
    // Answers saved before the needs-context marker was stripped on
    // parse still carry it glued to the text; clean on display so the
    // raw marker never shows, and recover the context button when
    // that old answer really could not answer.
    final parsed = isUser ? null : parseAiChatAnswer(message.text);
    final displayText = parsed?.text ?? message.text;
    final showNeedsContext =
        !isUser &&
        isLatestAnswer &&
        _lastQuestionNeedsContext(document) &&
        ((parsed?.needsContext ?? false) ||
            // A saved flag on a clean text is a real request; on a
            // text still carrying the marker it is the old rule
            // trusting the marker alone, which the parse above has
            // already judged.
            (message.needsContext &&
                !message.text.contains(aiChatNeedsContextMarker)));
    final showNeedsFullDocument =
        !isUser &&
        isLatestAnswer &&
        // The escalation must belong to the last question: a newer
        // question that failed/cancelled leaves this answer latest,
        // and its button would send the full document for a question
        // that never asked for it.
        _lastQuestionNeedsFullDocument(document) &&
        // A saved request from before the criterion existed (or
        // under a roomier provider) must not offer a send that
        // cannot fit: it would only re-run extraction.
        _escalationPossible(document) &&
        ((parsed?.needsFullDocument ?? false) ||
            (message.needsFullDocument &&
                !message.text.contains(aiChatNeedsFullDocumentMarker)));
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(
          color: isUser ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.excerpt != null && message.excerpt!.isNotEmpty) ...[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.format_quote_rounded, size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      message.excerpt!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(fontStyle: FontStyle.italic),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (isUser)
              SelectableText(message.text)
            else
              MarkdownBody(
                data: displayText,
                selectable: true,
                // Answers come from an AI; never let them pull remote
                // images just by opening the chat.
                imageBuilder: (uri, title, alt) => Text(alt ?? title ?? ''),
              ),
            if (showNeedsFullDocument) ...[
              const SizedBox(height: 10),
              Text(
                l10n.aiChatNeedsFullDocumentHint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: aiReady && !generating
                    ? () => _sendFullDocument(document)
                    : null,
                icon: const Icon(Icons.description_rounded, size: 18),
                label: Text(l10n.aiChatNeedsFullDocument),
              ),
            ],
            if (showNeedsContext) ...[
              const SizedBox(height: 10),
              Text(
                l10n.aiChatNeedsContextHint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                // Attaching while an answer generates would be refused
                // by the controller; say so by disabling, not by
                // silently doing nothing after the picker.
                onPressed: aiReady && !generating
                    ? () => _attachContext(document)
                    : null,
                icon: const Icon(Icons.attach_file_rounded, size: 18),
                label: Text(l10n.aiChatNeedsContext),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Multi-select of other documents whose summaries will be attached.
/// Says plainly, per document, whether a summary already exists or will
/// be generated first — the full text is never what gets attached.
class _AiChatContextPicker extends StatefulWidget {
  const _AiChatContextPicker({
    required this.controller,
    required this.documentId,
  });
  final AppController controller;
  final String documentId;

  @override
  State<_AiChatContextPicker> createState() => _AiChatContextPickerState();
}

enum _PickerSummaryState { alreadyAttached, hasSummary, willGenerate }

class _AiChatContextPickerState extends State<_AiChatContextPicker> {
  final _selected = <String>{};

  /// Candidates and their summary state, computed once when the
  /// picker opens: checking staleness hashes the whole document, and
  /// doing that per row per rebuild (every checkbox tap) hashed the
  /// entire library on the UI thread. The attach itself revalidates
  /// against the live documents, so a snapshot here is safe.
  late final List<LibraryDocument> _candidates;
  late final Map<String, _PickerSummaryState> _states;

  @override
  void initState() {
    super.initState();
    final attachedIds = {
      for (final attachment
          in widget.controller
                  .aiChatForDocument(widget.documentId)
                  ?.contextAttachments ??
              const <AiChatContextAttachment>[])
        attachment.documentId,
    };
    _candidates = widget.controller.documents
        .where((document) => document.id != widget.documentId)
        .toList(growable: false);
    _states = {
      for (final document in _candidates)
        document.id: attachedIds.contains(document.id)
            ? _PickerSummaryState.alreadyAttached
            : widget.controller.summaryForDocument(document.id) != null &&
                  !widget.controller
                      .summaryForDocument(document.id)!
                      .isStaleFor(document)
            ? _PickerSummaryState.hasSummary
            : _PickerSummaryState.willGenerate,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SheetScaffold.list(
      title: l10n.aiChatContextTitle,
      description: l10n.aiChatContextDescription,
      footer: SheetPrimaryFooter(
        label: l10n.aiChatContextAttach,
        icon: Icons.attach_file_rounded,
        onPressed: _selected.isEmpty
            ? null
            : () => Navigator.pop(context, [
                for (final document in _candidates)
                  if (_selected.contains(document.id)) document,
              ]),
      ),
      itemCount: _candidates.length,
      itemBuilder: (context, index) {
        final document = _candidates[index];
        final state = _states[document.id]!;
        final already = state == _PickerSummaryState.alreadyAttached;
        return CheckboxListTile(
          value: already ? true : _selected.contains(document.id),
          onChanged: already
              ? null
              : (value) => setState(() {
                  if (value == true) {
                    _selected.add(document.id);
                  } else {
                    _selected.remove(document.id);
                  }
                }),
          title: Text(
            document.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(switch (state) {
            _PickerSummaryState.alreadyAttached => l10n.aiChatContextAlready,
            _PickerSummaryState.hasSummary => l10n.aiChatContextHasSummary,
            _PickerSummaryState.willGenerate => l10n.aiChatContextWillGenerate,
          }),
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
        );
      },
    );
  }
}

/// Owns the excerpt [TextEditingController] across the modal sheet's closing
/// animation so keyboard-inset rebuilds never touch a disposed controller.
class _ExcerptEntrySheet extends StatefulWidget {
  const _ExcerptEntrySheet({required this.initialValue});

  final String initialValue;

  @override
  State<_ExcerptEntrySheet> createState() => _ExcerptEntrySheetState();
}

class _ExcerptEntrySheetState extends State<_ExcerptEntrySheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetPrompt(
    title: context.l10n.aiChatExcerpt,
    content: TextField(
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: 8,
      decoration: InputDecoration(hintText: context.l10n.aiChatExcerptHint),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: Text(context.l10n.aiSave),
      ),
    ],
  );
}
