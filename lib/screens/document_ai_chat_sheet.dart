import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../l10n/l10n.dart';
import '../models/document_ai_chat.dart';
import '../models/library_document.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_summary_engine.dart';
import '../services/ai/summary_generation_manager.dart';
import '../state/app_controller.dart';
import '../widgets/sheet_scaffold.dart';
import 'ai_settings_sheet.dart';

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

class _DocumentAiChatSheetState extends State<DocumentAiChatSheet> {
  AiSummaryConfig? _config;
  bool _localInstalled = false;
  String? _excerpt;
  String? _notice;
  bool _sending = false;
  final _questionController = TextEditingController();

  LocalSummaryEngine get _localEngine =>
      widget.localEngine ?? createLocalSummaryEngine();

  bool get _aiReady {
    final config = _config;
    if (config == null) return false;
    return config.geminiReady ||
        (config.mode == AiSummaryMode.local && _localInstalled);
  }

  String get _localeTag =>
      WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();

  @override
  void initState() {
    super.initState();
    _excerpt = widget.initialExcerpt;
    unawaited(_loadConfig());
  }

  @override
  void dispose() {
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    AiSummaryConfig config;
    try {
      config = await widget.controller.aiSummaryConfig.load();
    } catch (_) {
      if (mounted) setState(() => _config = const AiSummaryConfig());
      return;
    }
    var installed = false;
    if (config.mode == AiSummaryMode.local) {
      installed = await _localEngine.isInstalled(
        localSummaryModelById(config.localModelId),
      );
    }
    if (mounted) {
      setState(() {
        _config = config;
        _localInstalled = installed;
      });
    }
  }

  Future<void> _configure() async {
    await showAppSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => AiSettingsSheet(
        store: widget.controller.aiSummaryConfig,
        downloads: widget.controller.localModelDownloads,
      ),
    );
    await _loadConfig();
  }

  Future<void> _send(LibraryDocument document) async {
    final config = _config;
    final question = _questionController.text.trim();
    // Never eat the typed question: while an answer is generating (or
    // a send is already in flight) the text stays in the field, and
    // it is only cleared once the question was actually accepted.
    if (config == null ||
        question.isEmpty ||
        !_aiReady ||
        _sending ||
        widget.controller.aiChatGeneration.isRunning(document.id)) {
      return;
    }
    final excerpt = _excerpt;
    setState(() {
      _sending = true;
      _notice = null;
    });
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

  Future<void> _retry(LibraryDocument document) async {
    final config = _config;
    final last = widget.controller
        .aiChatForDocument(document.id)
        ?.lastUserMessage;
    if (config == null || last == null || !_aiReady) return;
    setState(() => _notice = null);
    await widget.controller.startAiChatQuestion(
      document: document,
      config: config,
      localeTag: _localeTag,
      question: last.text,
      excerpt: last.excerpt,
      retryLastQuestion: true,
      client: widget.client,
      localEngine: widget.localEngine,
    );
  }

  Future<void> _attachContext(LibraryDocument document) async {
    final config = _config;
    if (config == null || !_aiReady) return;
    final chosen = await showAppSheet<List<LibraryDocument>>(
      context: context,
      builder: (_) => _AiChatContextPicker(
        controller: widget.controller,
        documentId: document.id,
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    setState(() => _notice = null);
    final plan = await widget.controller.attachAiChatContext(
      document: document,
      config: config,
      localeTag: _localeTag,
      chosen: chosen,
      client: widget.client,
      localEngine: widget.localEngine,
    );
    if (!mounted || plan == null) return;
    final l10n = context.l10n;
    setState(() {
      _notice = [
        if (plan.attachments.isNotEmpty)
          l10n.aiChatContextAttached(
            plan.attachments.map((a) => a.title).join(', '),
          ),
        if (plan.overBudgetTitles.isNotEmpty)
          l10n.aiChatContextOverBudget(plan.overBudgetTitles.join(', ')),
        if (plan.unavailableTitles.isNotEmpty)
          l10n.aiChatContextUnavailable(plan.unavailableTitles.join(', ')),
      ].join('\n');
      if (_notice!.isEmpty) _notice = null;
    });
  }

  Future<void> _editExcerpt() async {
    final controller = TextEditingController(text: _excerpt ?? '');
    final result = await showAppSheet<String>(
      context: context,
      builder: (sheetContext) => SheetPrompt(
        title: sheetContext.l10n.aiChatExcerpt,
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          decoration: InputDecoration(
            hintText: sheetContext.l10n.aiChatExcerptHint,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(sheetContext),
            child: Text(sheetContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(sheetContext, controller.text.trim()),
            child: Text(sheetContext.l10n.aiSave),
          ),
        ],
      ),
    );
    controller.dispose();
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
    if (mounted) setState(() => _notice = null);
  }

  String _failureText(SummaryFailure failure) => switch (failure) {
    SummaryFailure.notConfigured => context.l10n.summaryErrorNotConfigured,
    SummaryFailure.emptyDocument => context.l10n.aiChatErrorEmptyDocument,
    SummaryFailure.authentication => context.l10n.summaryErrorAuthentication,
    SummaryFailure.quota => context.l10n.summaryErrorQuota,
    SummaryFailure.network => context.l10n.summaryErrorNetwork,
    SummaryFailure.provider => context.l10n.summaryErrorProvider,
    SummaryFailure.emptyResult => context.l10n.aiChatErrorGeneric,
    SummaryFailure.cancelled => '',
  };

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
        final jobError =
            job == null || generating || cancelled || job.failure == null
            ? null
            : _failureText(job.failure!);
        final droppedTitles = widget.controller.aiChatDroppedContextTitles(
          widget.documentId,
        );
        final lastMessage = chat?.messages.lastOrNull;
        final awaitingAnswer =
            lastMessage?.role == AiChatRole.user ||
            lastMessage?.role == AiChatRole.context;
        return SheetScaffold(
          title: l10n.aiChatTitle,
          description: document == null
              ? null
              : '${document.title}.${document.extension}',
          footer: document == null
              ? null
              : _composer(context, document, generating: generating),
          children: [
            if (document == null)
              Text(l10n.summaryEmpty)
            else ...[
              if (chat != null && chat.contextAttachments.isNotEmpty) ...[
                Text(
                  l10n.aiChatAttachedList,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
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
                const SizedBox(height: 12),
              ],
              if (chat == null || chat.messages.isEmpty)
                Text(l10n.aiChatEmpty)
              else
                for (final message in chat.messages)
                  _messageBubble(
                    context,
                    document,
                    message,
                    generating: generating,
                  ),
              if (generating) ...[
                const SizedBox(height: 12),
                Row(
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
              ],
              if (jobError != null && jobError.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  jobError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                if (awaitingAnswer && _aiReady)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _retry(document),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(l10n.aiChatRetry),
                    ),
                  ),
              ],
              if (cancelled && awaitingAnswer) ...[
                const SizedBox(height: 12),
                Text(l10n.aiChatCancelled),
                if (_aiReady)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _retry(document),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(l10n.aiChatRetry),
                    ),
                  ),
              ],
              if (droppedTitles.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(l10n.aiChatContextDropped(droppedTitles.join(', '))),
              ],
              if (_notice != null) ...[
                const SizedBox(height: 12),
                Text(_notice!),
              ],
              if (_config != null && !_aiReady) ...[
                const SizedBox(height: 16),
                Text(l10n.aiChatAiOff),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _configure,
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: Text(l10n.summaryConfigureAi),
                ),
              ],
              if (chat != null && chat.messages.isNotEmpty) ...[
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: generating ? null : _deleteChat,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(l10n.aiChatDelete),
                  ),
                ),
              ],
            ],
          ],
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
              onPressed: _aiReady ? _editExcerpt : null,
            ),
            Expanded(
              child: TextField(
                controller: _questionController,
                enabled: _aiReady && !generating && !_sending,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: generating || _sending
                    ? null
                    : (_) => _send(document),
                decoration: InputDecoration(
                  hintText: l10n.aiChatHint,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _aiReady && !generating && !_sending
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
                data: message.text,
                selectable: true,
                // Answers come from an AI; never let them pull remote
                // images just by opening the chat.
                imageBuilder: (uri, title, alt) => Text(alt ?? title ?? ''),
              ),
            if (!isUser && message.needsContext) ...[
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
                onPressed: _aiReady && !generating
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

class _AiChatContextPickerState extends State<_AiChatContextPicker> {
  final _selected = <String>{};

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final attachedIds = {
      for (final attachment
          in widget.controller
                  .aiChatForDocument(widget.documentId)
                  ?.contextAttachments ??
              const <AiChatContextAttachment>[])
        attachment.documentId,
    };
    final candidates = widget.controller.documents
        .where((document) => document.id != widget.documentId)
        .toList(growable: false);
    return SheetScaffold(
      title: l10n.aiChatContextTitle,
      description: l10n.aiChatContextDescription,
      footer: FilledButton.icon(
        onPressed: _selected.isEmpty
            ? null
            : () => Navigator.pop(context, [
                for (final document in candidates)
                  if (_selected.contains(document.id)) document,
              ]),
        icon: const Icon(Icons.attach_file_rounded),
        label: Text(l10n.aiChatContextAttach),
      ),
      children: [
        for (final document in candidates)
          CheckboxListTile(
            value: attachedIds.contains(document.id)
                ? true
                : _selected.contains(document.id),
            onChanged: attachedIds.contains(document.id)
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
            subtitle: Text(
              attachedIds.contains(document.id)
                  ? l10n.aiChatContextAlready
                  : widget.controller.summaryForDocument(document.id) != null &&
                        !widget.controller
                            .summaryForDocument(document.id)!
                            .isStaleFor(document)
                  ? l10n.aiChatContextHasSummary
                  : l10n.aiChatContextWillGenerate,
            ),
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
          ),
      ],
    );
  }
}
