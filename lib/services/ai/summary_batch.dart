import '../../models/document_summary.dart';
import '../../models/library_document.dart';
import 'gemini_summary_client.dart';

/// The most summaries one batch may generate, on either provider
/// (Elias's moderation cap, 3.0). Above it the confirmation sheet asks
/// for a smaller selection — a batch is never silently truncated to fit.
const summaryBatchCap = 20;

/// Why a document in a batch was not generated.
enum SummarySkipReason {
  /// A saved summary already matches the document; regenerating an
  /// up-to-date summary stays an individual, explicit action.
  upToDate,

  /// The summary is stale and the confirmation toggle left stale
  /// summaries out of this batch.
  staleExcluded,

  /// A summary for it is already queued or generating.
  alreadyGenerating,

  /// Nothing to summarize; skipped without spending a call.
  empty,
}

/// How one selected document was classified for a batch.
enum SummaryBatchCategory {
  generateNew,
  generateStale,
  skipUpToDate,
  skipStaleExcluded,
  skipAlreadyGenerating,
  skipEmpty;

  bool get generates =>
      this == SummaryBatchCategory.generateNew ||
      this == SummaryBatchCategory.generateStale;

  SummarySkipReason? get skipReason => switch (this) {
    SummaryBatchCategory.generateNew ||
    SummaryBatchCategory.generateStale => null,
    SummaryBatchCategory.skipUpToDate => SummarySkipReason.upToDate,
    SummaryBatchCategory.skipStaleExcluded => SummarySkipReason.staleExcluded,
    SummaryBatchCategory.skipAlreadyGenerating =>
      SummarySkipReason.alreadyGenerating,
    SummaryBatchCategory.skipEmpty => SummarySkipReason.empty,
  };
}

class SummaryBatchPlanEntry {
  const SummaryBatchPlanEntry(this.document, this.category);
  final LibraryDocument document;
  final SummaryBatchCategory category;
}

/// The classification of a whole selection, computed once and shown in
/// the confirmation sheet before anything is sent anywhere.
class SummaryBatchPlan {
  const SummaryBatchPlan(this.entries);
  final List<SummaryBatchPlanEntry> entries;

  int countOf(SummaryBatchCategory category) =>
      entries.where((entry) => entry.category == category).length;

  List<LibraryDocument> get toGenerate => [
    for (final entry in entries)
      if (entry.category.generates) entry.document,
  ];

  int get generateCount => toGenerate.length;

  /// Over the cap: the sheet asks for a smaller selection instead of
  /// quietly dropping the tail of this one.
  bool get overCap => generateCount > summaryBatchCap;
}

/// Classifies [documents] for a batch. Pure apart from the two lookups
/// it is handed, so the moderation rules are testable without a
/// controller: no summary generates, stale generates only with
/// [includeStale], up-to-date always skips, already-generating and
/// empty skip without a call.
///
/// Precedence when several apply: already generating first (that job
/// decides the outcome), then empty (no call is ever spent on it),
/// then up-to-date, then stale.
SummaryBatchPlan planSummaryBatch(
  List<LibraryDocument> documents, {
  required bool includeStale,
  required DocumentSummary? Function(String documentId) summaryFor,
  required bool Function(String documentId) isGenerating,
}) {
  final seen = <String>{};
  final entries = <SummaryBatchPlanEntry>[];
  for (final document in documents) {
    // A folder and a document inside it can both be selected; the
    // expansion already dedupes, this keeps the plan honest anyway.
    if (!seen.add(document.id)) continue;
    final summary = summaryFor(document.id);
    final category = isGenerating(document.id)
        ? SummaryBatchCategory.skipAlreadyGenerating
        : document.content.trim().isEmpty
        ? SummaryBatchCategory.skipEmpty
        : summary == null
        ? SummaryBatchCategory.generateNew
        : summary.isStaleFor(document)
        ? includeStale
              ? SummaryBatchCategory.generateStale
              : SummaryBatchCategory.skipStaleExcluded
        : SummaryBatchCategory.skipUpToDate;
    entries.add(SummaryBatchPlanEntry(document, category));
  }
  return SummaryBatchPlan(entries);
}

/// How many generation passes [documents] will take at [chunkChars]
/// per part: one per part, plus the combine pass for a document split
/// into parts. An estimate, said as one in the sheet — a very long
/// document can need a second combine round, and the sheet never
/// invents a price from it (the Gemini model is user-editable and the
/// app does not know Google's table).
int estimatedSummaryPasses(
  Iterable<LibraryDocument> documents, {
  required int chunkChars,
}) {
  var passes = 0;
  for (final document in documents) {
    final chunks = splitSummaryChunks(
      document.content,
      maxChars: chunkChars,
    ).length;
    passes += chunks <= 1 ? 1 : chunks + 1;
  }
  return passes;
}
