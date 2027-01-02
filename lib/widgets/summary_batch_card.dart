import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../l10n/l10n.dart';
import '../screens/summary_batch_sheet.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_summary_engine.dart';
import '../services/ai/summary_generation_manager.dart';
import '../state/app_controller.dart';
import '../theme/sepia_theme.dart';
import 'sheet_scaffold.dart';

/// The floating batch card (3.0): while a batch of summaries runs in
/// the background, this is the visible way back to it — progress per
/// document, cancel one or the whole batch, tap for the full detail.
///
/// It lives in the library and in the editor (hidden while the
/// keyboard is up there), and deliberately not over reading: reading
/// keeps its clean chrome and its button priority, and the batch is
/// waiting in the library when the reader comes back. A finished
/// batch stays until dismissed, so failures and their retry are
/// never lost by closing a sheet at the wrong moment.
class SummaryBatchCard extends StatelessWidget {
  const SummaryBatchCard({
    super.key,
    required this.controller,
    this.client,
    this.localEngine,
    this.onHeightChanged,
  });

  final AppController controller;

  /// Injectable for tests; forwarded to the detail sheet.
  final GeminiSummaryClient? client;
  final LocalSummaryEngine? localEngine;

  /// Reports the card's laid-out height (0 while no batch shows), so
  /// the screen under it can leave compensating bottom padding and
  /// its last row / end of text can scroll clear of the card instead
  /// of hiding behind it. The height varies with the active lines,
  /// so it is measured, never estimated.
  final ValueChanged<double>? onHeightChanged;

  void _openDetail(BuildContext context) {
    showAppSheet<void>(
      context: context,
      builder: (_) => SummaryBatchSheet(
        controller: controller,
        openDetail: true,
        client: client,
        localEngine: localEngine,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.summaryGeneration,
      builder: (context, _) {
        final batch = controller.summaryGeneration.batch;
        final content = batch == null
            ? const SizedBox.shrink(key: ValueKey('summary-batch-hidden'))
            : KeyedSubtree(
                key: const ValueKey('summary-batch-card'),
                child: _card(context, batch),
              );
        final onHeightChanged = this.onHeightChanged;
        if (onHeightChanged == null) return content;
        return _MeasureHeight(onChange: onHeightChanged, child: content);
      },
    );
  }

  Widget _card(BuildContext context, SummaryBatch batch) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final active = batch.items.where((item) => item.isActive).toList();
    final shown = active.take(3).toList();
    final moreActive = active.length - shown.length;
    // "Summaries ready" only when everything meant to generate did:
    // a batch mostly cancelled with one done is not a finished batch,
    // and the title must not claim it is.
    final finishedClean =
        !batch.isActive && batch.total > 0 && batch.doneCount == batch.total;
    final title = finishedClean
        ? l10n.summaryBatchCardDone
        : batch.isActive
        ? l10n.summaryBatchCardTitle(batch.doneCount, batch.total)
        : l10n.summaryBatchDetailTitle;
    final subtitle = [
      l10n.summaryBatchProgress(batch.doneCount, batch.total),
      if (batch.failedCount > 0)
        '${l10n.summaryBatchFailed}: ${batch.failedCount}',
    ].join(' · ');
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SepiaRadii.large),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      elevation: 6,
      shadowColor: scheme.shadow.withValues(alpha: .25),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetail(context),
        // Bounded and scrollable: in a short viewport (landscape,
        // large text) the card's rows overflowed the screen with
        // nowhere to go. The measured height the screen pads for
        // is this capped height, so the padding stays honest.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.6,
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: SizedBox.square(
                          dimension: 34,
                          child: Icon(
                            Icons.auto_awesome_rounded,
                            color: scheme.onPrimaryContainer,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      if (batch.isActive)
                        IconButton(
                          tooltip: l10n.summaryBatchCancelBatch,
                          onPressed: controller.summaryGeneration.cancelBatch,
                          icon: const Icon(Icons.stop_circle_outlined),
                        )
                      else
                        IconButton(
                          tooltip: l10n.summaryBatchDismiss,
                          onPressed: controller.summaryGeneration.dismissBatch,
                          icon: const Icon(Icons.close_rounded),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(SepiaRadii.small),
                    child: LinearProgressIndicator(
                      value: batch.total == 0
                          ? 1
                          : batch.settledCount / batch.total,
                      minHeight: 5,
                    ),
                  ),
                  for (final item in shown) _activeRow(context, item),
                  if (moreActive > 0 || !batch.isActive) ...[
                    const SizedBox(height: 6),
                    Text(
                      moreActive > 0
                          ? l10n.summaryBatchCardQueuedMore(moreActive)
                          : l10n.summaryBatchCardHint,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _activeRow(BuildContext context, SummaryGenerationJob item) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final running = item.state == SummaryGenerationState.running;
    final status = running
        ? item.progressTotal > 1
              ? l10n.summaryBatchRunningPart(
                  item.progressDone + 1 > item.progressTotal
                      ? item.progressTotal
                      : item.progressDone + 1,
                  item.progressTotal,
                )
              : l10n.summaryBatchRunning
        : l10n.summaryBatchQueued;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          if (running)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            )
          else
            Icon(
              Icons.schedule_rounded,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.summaryBatchCancelOne,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            onPressed: () =>
                controller.summaryGeneration.cancel(item.documentId),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

/// Reports the child's laid-out height after the frame, whenever it
/// changes — the same measuring the library header uses for its
/// floating bar.
class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({required this.onChange, required super.child});

  final ValueChanged<double> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureHeightRenderObject(onChange);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _MeasureHeightRenderObject renderObject,
  ) {
    renderObject.onChange = onChange;
  }
}

class _MeasureHeightRenderObject extends RenderProxyBox {
  _MeasureHeightRenderObject(this.onChange);

  ValueChanged<double> onChange;
  double? _previous;

  @override
  void performLayout() {
    super.performLayout();
    final height = child?.size.height ?? 0;
    if (height == _previous) return;
    _previous = height;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(height));
  }
}
