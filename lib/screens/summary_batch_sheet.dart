import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/library_document.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_summary_engine.dart';
import '../services/ai/summary_batch.dart';
import '../services/ai/summary_generation_manager.dart';
import '../state/app_controller.dart';
import '../theme/sepia_theme.dart';
import '../widgets/sheet_scaffold.dart';
import 'ai_sheet_support.dart';

/// The batch-summary window: first the confirmation (the moderation
/// heart — what generates, what skips and why, how many calls it
/// spends), then, once started, the batch detail with a line per
/// document. Closing it never stops the batch; the floating card is
/// the way back to this same detail.
///
/// [documents] is the selection already expanded by the library
/// (folders become their whole subtree), so the total shown here is
/// the real one. With [openDetail] the sheet opens straight on the
/// current batch, which is how the card opens it.
class SummaryBatchSheet extends StatefulWidget {
  const SummaryBatchSheet({
    super.key,
    required this.controller,
    this.documents = const [],
    this.openDetail = false,
    this.onBatchStarted,
    this.client,
    this.localEngine,
  });

  final AppController controller;
  final List<LibraryDocument> documents;
  final bool openDetail;

  /// Called once the batch actually starts, so the library can clear
  /// the selection it came from. Cancelling the confirmation keeps it.
  final VoidCallback? onBatchStarted;

  /// Injectable for tests; production builds the real clients.
  final GeminiSummaryClient? client;
  final LocalSummaryEngine? localEngine;

  @override
  State<SummaryBatchSheet> createState() => _SummaryBatchSheetState();
}

class _SummaryBatchSheetState extends State<SummaryBatchSheet>
    with AiSheetSupport {
  bool _includeStale = true;
  late bool _showDetail = widget.openDetail;
  String? _notice;

  /// Classified once when the sheet opens (hashing every selected
  /// document on every rebuild would punish a big folder), with stale
  /// counted as generating; the toggle only moves that one category
  /// between generate and skip. Starting recomputes the plan in the
  /// controller, so this snapshot is a preview, never the authority.
  late final SummaryBatchPlan _plan = widget.controller.summaryBatchPlan(
    widget.documents,
    includeStale: true,
  );

  @override
  AppController get aiController => widget.controller;

  @override
  LocalSummaryEngine? get aiLocalEngine => widget.localEngine;

  @override
  void initState() {
    super.initState();
    unawaited(loadAiConfig());
  }

  int get _staleCount => _plan.countOf(SummaryBatchCategory.generateStale);

  int get _generateCount =>
      _plan.countOf(SummaryBatchCategory.generateNew) +
      (_includeStale ? _staleCount : 0);

  List<LibraryDocument> get _toGenerate => [
    for (final entry in _plan.entries)
      if (entry.category == SummaryBatchCategory.generateNew ||
          (_includeStale &&
              entry.category == SummaryBatchCategory.generateStale))
        entry.document,
  ];

  bool get _overCap => _generateCount > summaryBatchCap;

  void _start() {
    final config = aiConfig;
    if (config == null) return;
    final result = widget.controller.startSummaryBatch(
      documents: widget.documents,
      includeStale: _includeStale,
      config: config,
      localeTag: WidgetsBinding.instance.platformDispatcher.locale
          .toLanguageTag(),
      client: widget.client,
      localEngine: widget.localEngine,
    );
    switch (result) {
      case SummaryBatchStartResult.started:
        widget.onBatchStarted?.call();
        setState(() {
          _notice = null;
          _showDetail = true;
        });
      case SummaryBatchStartResult.alreadyRunning:
        setState(() => _showDetail = true);
      case SummaryBatchStartResult.overCap:
        setState(
          () => _notice = context.l10n.summaryBatchCap(
            _generateCount,
            summaryBatchCap,
          ),
        );
      case SummaryBatchStartResult.nothingToGenerate:
        setState(() => _notice = context.l10n.summaryBatchNothing);
      case SummaryBatchStartResult.notReady:
        // The config changed under the sheet; reload and let the
        // not-ready explanation below say what is missing.
        unawaited(loadAiConfig());
    }
  }

  void _retry() {
    final config = aiConfig;
    if (config == null) return;
    widget.controller.retrySummaryBatch(
      config: config,
      localeTag: WidgetsBinding.instance.platformDispatcher.locale
          .toLanguageTag(),
      client: widget.client,
      localEngine: widget.localEngine,
    );
  }

  /// Why generation cannot run yet, in the user's terms, or null when
  /// it can. The sheet explains and offers the settings instead of
  /// generating — the button is visible with the AI off, like the
  /// individual summary's.
  String? _notReadyText(BuildContext context) {
    final config = aiConfig;
    if (config == null || aiReady) return null;
    return switch (config.mode) {
      AiSummaryMode.off => context.l10n.summaryAiOff,
      AiSummaryMode.local => context.l10n.summaryBatchLocalMissing,
      AiSummaryMode.gemini =>
        config.geminiApiKey.trim().isEmpty
            ? context.l10n.summaryBatchNoKey
            : config.geminiConsentNeedsRenewal
            ? context.l10n.aiGeminiConsentRenewal
            : context.l10n.summaryBatchNoConsent,
    };
  }

  String _providerLine(BuildContext context) {
    final config = aiConfig!;
    if (config.mode == AiSummaryMode.local) {
      final model = localSummaryModelById(config.localModelId);
      return context.l10n.summaryBatchLocalLine(
        estimatedSummaryPasses(_toGenerate, chunkChars: model.chunkChars),
      );
    }
    // The consent text already covers sending the chosen documents;
    // the batch changes the quantity, so the confirmation says the
    // number of calls out loud. No price: the model is editable and
    // the app does not know Google's table.
    return context.l10n.summaryBatchGeminiLine(
      estimatedSummaryPasses(_toGenerate, chunkChars: 100000),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.summaryGeneration,
      ]),
      builder: (context, _) {
        final batch = widget.controller.summaryGeneration.batch;
        final detail = _showDetail && batch != null;
        return SheetScaffold(
          title: detail
              ? context.l10n.summaryBatchDetailTitle
              : context.l10n.summaryBatchTitle,
          footer: detail
              ? _detailFooter(context, batch)
              : _confirmFooter(context),
          children: detail
              ? _detailBody(context, batch)
              : _confirmBody(context),
        );
      },
    );
  }

  Widget _confirmFooter(BuildContext context) {
    final activeBatch = widget.controller.summaryGeneration.hasActiveBatch;
    if (activeBatch) {
      return SheetPrimaryFooter(
        label: context.l10n.summaryBatchOpenDetail,
        icon: Icons.auto_awesome_rounded,
        onPressed: () => setState(() => _showDetail = true),
      );
    }
    if (aiConfig != null && !aiReady) {
      return SheetPrimaryFooter(
        label: context.l10n.summaryConfigureAi,
        icon: Icons.auto_awesome_rounded,
        onPressed: configureAi,
      );
    }
    return SheetPrimaryFooter(
      label: context.l10n.summaryBatchGenerate(_generateCount),
      icon: Icons.auto_awesome_rounded,
      onPressed:
          aiConfig == null ||
              _overCap ||
              (_plan.truncated && _includeStale) ||
              _generateCount == 0
          ? null
          : _start,
    );
  }

  List<Widget> _confirmBody(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final notReady = _notReadyText(context);
    final activeBatch = widget.controller.summaryGeneration.hasActiveBatch;
    Widget row(IconData icon, String text, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color ?? scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
    Widget note(String text, {bool warning = false}) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: warning ? scheme.errorContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SepiaRadii.medium),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: warning ? scheme.onErrorContainer : scheme.onSurfaceVariant,
        ),
      ),
    );
    final newCount = _plan.countOf(SummaryBatchCategory.generateNew);
    final upToDate = _plan.countOf(SummaryBatchCategory.skipUpToDate);
    final active = _plan.countOf(SummaryBatchCategory.skipAlreadyGenerating);
    final empty = _plan.countOf(SummaryBatchCategory.skipEmpty);
    return [
      Text(
        l10n.summaryBatchTotal(_plan.entries.length),
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      if (activeBatch) ...[
        note(l10n.summaryBatchAlreadyRunning),
        const SizedBox(height: 12),
      ],
      // A truncated plan's counts are partial: showing them as the
      // classification would lie, so the only honest line is the
      // ask for a smaller selection.
      if (_plan.truncated) ...[
        note(
          _includeStale
              ? l10n.summaryBatchTooLarge
              : l10n.summaryBatchTooLargeNewOnly,
          warning: _includeStale,
        ),
        const SizedBox(height: 12),
        // Excluding stale makes the unclassified tail skip either
        // way, so the exactly-counted new ones can still generate.
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: Icon(
            Icons.update_rounded,
            color: _includeStale ? scheme.primary : scheme.onSurfaceVariant,
          ),
          title: Text(l10n.summaryBatchStaleToggleUnknown),
          subtitle: Text(
            _includeStale
                ? l10n.summaryBatchStaleOn
                : l10n.summaryBatchStaleOff,
          ),
          value: _includeStale,
          onChanged: (value) => setState(() => _includeStale = value),
        ),
        if (!_includeStale && newCount > 0)
          row(
            Icons.auto_awesome_rounded,
            l10n.summaryBatchNew(newCount),
            color: scheme.primary,
          ),
        // Same readiness ladder as the untruncated body: the
        // provider line reads the loaded config, and toggling
        // stale off before it loads (or with the AI off) crashed
        // on aiConfig! / promised Gemini calls that cannot run.
        if (!_includeStale && _generateCount > 0) ...[
          const SizedBox(height: 12),
          if (aiConfig == null)
            const Center(child: CircularProgressIndicator())
          else if (notReady != null)
            note(notReady)
          else
            note(_providerLine(context)),
        ],
        if (_overCap) ...[
          const SizedBox(height: 12),
          note(
            l10n.summaryBatchCap(_generateCount, summaryBatchCap),
            warning: true,
          ),
        ],
      ] else ...[
        if (newCount > 0)
          row(
            Icons.auto_awesome_rounded,
            l10n.summaryBatchNew(newCount),
            color: scheme.primary,
          ),
        if (_staleCount > 0)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(
              Icons.update_rounded,
              color: _includeStale ? scheme.primary : scheme.onSurfaceVariant,
            ),
            title: Text(l10n.summaryBatchStaleToggle(_staleCount)),
            subtitle: Text(
              _includeStale
                  ? l10n.summaryBatchStaleOn
                  : l10n.summaryBatchStaleOff,
            ),
            value: _includeStale,
            onChanged: (value) => setState(() => _includeStale = value),
          ),
        if (upToDate > 0)
          row(
            Icons.check_circle_outline_rounded,
            l10n.summaryBatchSkipUpToDate(upToDate),
          ),
        if (active > 0)
          row(Icons.hourglass_top_rounded, l10n.summaryBatchSkipActive(active)),
        if (empty > 0)
          row(Icons.description_outlined, l10n.summaryBatchSkipEmpty(empty)),
        const SizedBox(height: 12),
        if (aiConfig == null)
          const Center(child: CircularProgressIndicator())
        else if (notReady != null)
          note(notReady)
        else if (_generateCount == 0)
          note(l10n.summaryBatchNothing)
        else
          note(_providerLine(context)),
        if (_overCap) ...[
          const SizedBox(height: 12),
          note(
            l10n.summaryBatchCap(_generateCount, summaryBatchCap),
            warning: true,
          ),
        ],
        if (_notice != null) ...[
          const SizedBox(height: 12),
          note(_notice!, warning: true),
        ],
      ],
    ];
  }

  Widget? _detailFooter(BuildContext context, SummaryBatch batch) {
    if (batch.isActive) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: widget.controller.summaryGeneration.cancelBatch,
          icon: const Icon(Icons.stop_circle_outlined),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(context.l10n.summaryBatchCancelBatch),
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (batch.failedCount > 0)
          if (aiReady)
            SheetPrimaryFooter(
              label: context.l10n.summaryBatchRetryFailed(batch.failedCount),
              icon: Icons.refresh_rounded,
              onPressed: _retry,
            )
          else
            SheetPrimaryFooter(
              label: context.l10n.summaryConfigureAi,
              icon: Icons.auto_awesome_rounded,
              onPressed: configureAi,
            ),
        TextButton(
          onPressed: () {
            widget.controller.summaryGeneration.dismissBatch();
            Navigator.pop(context);
          },
          child: Text(context.l10n.summaryBatchDismiss),
        ),
      ],
    );
  }

  List<Widget> _detailBody(BuildContext context, SummaryBatch batch) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fatal = batch.fatalFailure;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              l10n.summaryBatchProgress(batch.doneCount, batch.total),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          if (batch.failedCount > 0)
            Text(
              '${l10n.summaryBatchFailed}: ${batch.failedCount}',
              style: TextStyle(color: scheme.error),
            ),
        ],
      ),
      const SizedBox(height: 10),
      ClipRRect(
        borderRadius: BorderRadius.circular(SepiaRadii.small),
        child: LinearProgressIndicator(
          value: batch.total == 0 ? 1 : batch.settledCount / batch.total,
          minHeight: 6,
        ),
      ),
      if (fatal != null && batch.failedCount > 0) ...[
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(SepiaRadii.medium),
          ),
          child: Text(
            '${aiFailureText(fatal, emptyDocument: l10n.summaryErrorEmptyDocument, emptyResult: l10n.summaryErrorEmptyResult)}\n${l10n.summaryBatchStopped}',
            style: TextStyle(color: scheme.onErrorContainer),
          ),
        ),
      ],
      const SizedBox(height: 8),
      // Row cap: skipped lines can number in the hundreds for a
      // folder selection, and this body builds every row it is
      // given. The counts above and the retry button stay exact;
      // only the listing is capped, and it says so. Lines that
      // generated (or are generating, or failed) come first — at
      // most the batch cap of them — so the cap can never hide a
      // failure behind sixty skipped rows that preceded it in the
      // selection; skipped lines fill what is left.
      for (final item in [
        ...batch.items.where(
          (item) => item.state != SummaryGenerationState.skipped,
        ),
        ...batch.items.where(
          (item) => item.state == SummaryGenerationState.skipped,
        ),
      ].take(60))
        _detailRow(context, item),
      if (batch.items.length > 60)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            l10n.summaryBatchDetailMore(batch.items.length - 60),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
    ];
  }

  Widget _detailRow(BuildContext context, SummaryGenerationJob item) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, status) = switch (item.state) {
      SummaryGenerationState.queued => (
        Icons.schedule_rounded,
        scheme.onSurfaceVariant,
        l10n.summaryBatchQueued,
      ),
      SummaryGenerationState.running => (
        Icons.auto_awesome_rounded,
        scheme.primary,
        item.progressTotal > 1
            ? l10n.summaryBatchRunningPart(
                item.progressDone + 1 > item.progressTotal
                    ? item.progressTotal
                    : item.progressDone + 1,
                item.progressTotal,
              )
            : l10n.summaryBatchRunning,
      ),
      SummaryGenerationState.done => (
        Icons.check_circle_rounded,
        scheme.primary,
        l10n.summaryBatchDone,
      ),
      SummaryGenerationState.failed => (
        Icons.error_outline_rounded,
        scheme.error,
        item.documentChanged
            ? l10n.summaryDocumentChanged
            : item.failure == null
            ? l10n.summaryBatchFailed
            : '${l10n.summaryBatchFailed} · ${aiFailureText(item.failure!, emptyDocument: l10n.summaryErrorEmptyDocument, emptyResult: l10n.summaryErrorEmptyResult)}',
      ),
      SummaryGenerationState.cancelled => (
        Icons.cancel_outlined,
        scheme.onSurfaceVariant,
        l10n.summaryBatchCancelled,
      ),
      SummaryGenerationState.skipped => (
        Icons.skip_next_rounded,
        scheme.onSurfaceVariant,
        switch (item.skipReason) {
          SummarySkipReason.upToDate => l10n.summaryBatchSkippedUpToDate,
          SummarySkipReason.staleExcluded => l10n.summaryBatchSkippedStale,
          SummarySkipReason.alreadyGenerating => l10n.summaryBatchSkippedActive,
          SummarySkipReason.empty || null => l10n.summaryBatchSkippedEmpty,
          SummarySkipReason.unclassified =>
            l10n.summaryBatchSkippedUnclassified,
        },
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (item.state == SummaryGenerationState.running)
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: color),
            )
          else
            Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  status,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: item.state == SummaryGenerationState.failed
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (item.isActive)
            IconButton(
              tooltip: l10n.summaryBatchCancelOne,
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  widget.controller.summaryGeneration.cancel(item.documentId),
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
        ],
      ),
    );
  }
}
