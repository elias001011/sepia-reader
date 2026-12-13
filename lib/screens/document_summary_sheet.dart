import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../l10n/l10n.dart';
import '../models/document_summary.dart';
import '../models/library_document.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_summary_engine.dart';
import '../services/ai/summary_generation_manager.dart';
import '../state/app_controller.dart';
import '../widgets/sheet_scaffold.dart';
import 'ai_settings_sheet.dart';
import 'document_ai_chat_sheet.dart';

/// The summary window for one document.
///
/// Same window in every state: no summary yet (with the generate button),
/// generating, or the saved summary. Opening it never calls the AI — only
/// the generate/regenerate buttons send the document.
class DocumentSummarySheet extends StatefulWidget {
  const DocumentSummarySheet({
    super.key,
    required this.controller,
    required this.documentId,
    this.client,
    this.localEngine,
  });
  final AppController controller;
  final String documentId;

  /// Injectable for tests; production builds the real Gemini client.
  final GeminiSummaryClient? client;

  /// Injectable for tests; production uses the on-device engine.
  final LocalSummaryEngine? localEngine;

  @override
  State<DocumentSummarySheet> createState() => _DocumentSummarySheetState();
}

class _DocumentSummarySheetState extends State<DocumentSummarySheet> {
  AiSummaryConfig? _config;
  bool _localInstalled = false;
  String? _staleKey;
  bool _staleValue = false;

  LocalSummaryEngine get _localEngine =>
      widget.localEngine ?? createLocalSummaryEngine();

  bool get _aiReady {
    final config = _config;
    if (config == null) return false;
    return config.geminiReady ||
        (config.mode == AiSummaryMode.local && _localInstalled);
  }

  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadConfig());
  }

  // No dispose cancelling generation: it runs in the background above
  // this window and only the cancel button stops it.

  Future<void> _loadConfig() async {
    AiSummaryConfig config;
    try {
      config = await widget.controller.aiSummaryConfig.load();
    } catch (_) {
      if (mounted) {
        setState(() {
          _config = const AiSummaryConfig();
          _error = context.l10n.remoteStorageError;
        });
      }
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

  bool _isStale(DocumentSummary summary, LibraryDocument document) {
    // Hashing a multi-MB document on every rebuild is wasted UI work;
    // the answer only changes when the document or summary does.
    final key =
        '${document.id}:${document.updatedAt.microsecondsSinceEpoch}:'
        '${summary.updatedAt.microsecondsSinceEpoch}';
    if (_staleKey != key) {
      _staleKey = key;
      _staleValue = summary.isStaleFor(document);
    }
    return _staleValue;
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

  Future<void> _generate(
    LibraryDocument document, {
    required bool again,
  }) async {
    final config = _config;
    if (config == null ||
        widget.controller.summaryGeneration.isRunning(document.id)) {
      return;
    }
    if (again) {
      final confirmed = await showSheetConfirm(
        context: context,
        title: context.l10n.summaryRegenerate,
        message: context.l10n.summaryRegenerateConfirm,
        confirmLabel: context.l10n.summaryRegenerate,
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _error = null);
    widget.controller.summaryGeneration.dismiss(document.id);
    // The operating system's language, not the app's override and not the
    // document's language. Generation runs above this window: closing it
    // leaves the job running, only Cancel stops it.
    widget.controller.startSummaryGeneration(
      document: document,
      config: config,
      localeTag: WidgetsBinding.instance.platformDispatcher.locale
          .toLanguageTag(),
      client: widget.client,
      localEngine: widget.localEngine,
    );
  }

  String _failureText(SummaryFailure failure) => switch (failure) {
    SummaryFailure.notConfigured => context.l10n.summaryErrorNotConfigured,
    SummaryFailure.emptyDocument => context.l10n.summaryErrorEmptyDocument,
    SummaryFailure.authentication => context.l10n.summaryErrorAuthentication,
    SummaryFailure.quota => context.l10n.summaryErrorQuota,
    SummaryFailure.network => context.l10n.summaryErrorNetwork,
    SummaryFailure.provider => context.l10n.summaryErrorProvider,
    SummaryFailure.emptyResult => context.l10n.summaryErrorEmptyResult,
    SummaryFailure.cancelled => '',
  };

  Future<void> _delete() async {
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.summaryDelete,
      message: context.l10n.summaryDeleteConfirm,
      confirmLabel: context.l10n.summaryDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.controller.deleteDocumentSummary(widget.documentId);
    if (mounted) setState(() => _error = null);
  }

  String _dateText(DateTime date) {
    final local = date.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.summaryGeneration,
      ]),
      builder: (context, _) {
        final document = widget.controller.documentById(widget.documentId);
        final job = widget.controller.summaryGeneration.jobFor(
          widget.documentId,
        );
        final generating = job?.state == SummaryGenerationState.running;
        final jobError =
            job == null ||
                generating ||
                job.state == SummaryGenerationState.cancelled
            ? null
            : job.documentChanged
            ? context.l10n.summaryDocumentChanged
            : job.failure == null
            ? null
            : _failureText(job.failure!);
        final shownError = _error ?? jobError;
        final summary = widget.controller.summaryForDocument(widget.documentId);
        final config = _config;
        return SheetScaffold(
          title: context.l10n.summaryTitle,
          description: document == null
              ? null
              : '${document.title}.${document.extension}',
          children: [
            if (document != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: () => showAppSheet<void>(
                    context: context,
                    builder: (_) => DocumentAiChatSheet(
                      controller: widget.controller,
                      documentId: widget.documentId,
                      client: widget.client,
                      localEngine: widget.localEngine,
                    ),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline_rounded),
                  label: Text(context.l10n.aiChatOpen),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (document == null)
              Text(context.l10n.summaryEmpty)
            else if (generating) ...[
              const SizedBox(height: 8),
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 16),
              Center(
                child: Text(
                  job!.progressTotal > 1
                      ? context.l10n.summaryGeneratingPart(
                          job.progressDone + 1 > job.progressTotal
                              ? job.progressTotal
                              : job.progressDone + 1,
                          job.progressTotal,
                        )
                      : context.l10n.summaryGenerating,
                ),
              ),
              const SizedBox(height: 16),
              Center(
                child: OutlinedButton(
                  onPressed: () => widget.controller.summaryGeneration.cancel(
                    widget.documentId,
                  ),
                  child: Text(context.l10n.summaryCancel),
                ),
              ),
            ] else if (summary != null) ...[
              if (_isStale(summary, document)) ...[
                Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(context.l10n.summaryStale)),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              MarkdownBody(
                data: summary.text,
                selectable: true,
                // The summary text comes from an AI; never let it pull
                // remote images just by opening this window.
                imageBuilder: (uri, title, alt) => Text(alt ?? title ?? ''),
              ),
              const SizedBox(height: 16),
              Text(
                context.l10n.summaryMeta(
                  summary.model,
                  summary.locale,
                  _dateText(summary.updatedAt),
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (shownError != null) ...[
                const SizedBox(height: 12),
                Text(
                  shownError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: summary.text),
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(context.l10n.summaryCopied)),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded),
                    label: Text(context.l10n.summaryCopy),
                  ),
                  if (config != null && !_aiReady)
                    OutlinedButton.icon(
                      onPressed: _configure,
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: Text(context.l10n.summaryConfigureAi),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: config == null
                          ? null
                          : () => _generate(document, again: true),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(context.l10n.summaryRegenerate),
                    ),
                  TextButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(context.l10n.summaryDelete),
                  ),
                ],
              ),
            ] else ...[
              Text(context.l10n.summaryEmpty),
              const SizedBox(height: 16),
              if (config != null && !_aiReady) ...[
                Text(context.l10n.summaryAiOff),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _configure,
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: Text(context.l10n.summaryConfigureAi),
                ),
              ] else
                FilledButton.icon(
                  onPressed: config == null
                      ? null
                      : () => _generate(document, again: false),
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: Text(context.l10n.summaryGenerate),
                ),
              if (shownError != null) ...[
                const SizedBox(height: 12),
                Text(
                  shownError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}
