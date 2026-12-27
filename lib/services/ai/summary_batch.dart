import '../../models/document_summary.dart';
import '../../models/library_document.dart';

/// The most summaries one batch may generate, on either provider
/// (Elias's moderation cap, 3.0). Above it the confirmation sheet asks
/// for a smaller selection — a batch is never silently truncated to fit.
const summaryBatchCap = 20;

/// How many documents one classification may hash to tell stale from
/// up-to-date. Classification runs on the UI thread when the sheet
/// opens (and again when the batch starts); a folder selection of
/// hundreds of summarized documents must not hash the whole library
/// to answer a confirmation. Past this, the plan is truncated and
/// the sheet asks for a smaller selection instead of guessing.
const summaryBatchMaxClassifiedHashes = 200;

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

  /// Not classified: the hash budget ran out before this document,
  /// so a batch with stale summaries excluded skipped it either way
  /// instead of guessing whether it was stale or up to date.
  unclassified,
}

/// How one selected document was classified for a batch.
enum SummaryBatchCategory {
  generateNew,
  generateStale,
  skipUpToDate,
  skipStaleExcluded,
  skipAlreadyGenerating,
  skipEmpty,

  /// Not classified: the hash budget ran out, so telling stale
  /// from up-to-date would mean hashing without a bound. Such a
  /// plan only starts with stale summaries excluded, where the
  /// unclassified tail skips either way.
  unclassified;

  bool get generates =>
      this == SummaryBatchCategory.generateNew ||
      this == SummaryBatchCategory.generateStale;

  SummarySkipReason? get skipReason => switch (this) {
    SummaryBatchCategory.generateNew ||
    SummaryBatchCategory.generateStale => null,
    SummaryBatchCategory.unclassified => SummarySkipReason.unclassified,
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
  const SummaryBatchPlan(this.entries, {this.truncated = false});
  final List<SummaryBatchPlanEntry> entries;

  /// Classification stopped hashing before every document was
  /// classified (see [summaryBatchMaxClassifiedHashes]): counts are
  /// partial and some entries are [SummaryBatchCategory.unclassified].
  /// Such a plan only starts with stale summaries excluded.
  final bool truncated;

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
  int maxHashes = summaryBatchMaxClassifiedHashes,
}) {
  final seen = <String>{};
  final entries = <SummaryBatchPlanEntry>[];
  var hashes = 0;
  var truncated = false;
  // Empty means no non-whitespace anywhere; scanning for it stops at
  // the first real character instead of trimming (copying) a whole
  // book to find out.
  final nonWhitespace = RegExp(r'\S');
  for (final document in documents) {
    // A folder and a document inside it can both be selected; the
    // expansion already dedupes, this keeps the plan honest anyway.
    if (!seen.add(document.id)) continue;
    final summary = summaryFor(document.id);
    final SummaryBatchCategory category;
    if (isGenerating(document.id)) {
      category = SummaryBatchCategory.skipAlreadyGenerating;
    } else if (!nonWhitespace.hasMatch(document.content)) {
      category = SummaryBatchCategory.skipEmpty;
    } else if (summary == null) {
      category = SummaryBatchCategory.generateNew;
    } else if (hashes >= maxHashes) {
      // Bounded work on the UI thread: past the hash budget the
      // rest stay unclassified and the sheet asks for a smaller
      // selection. Stale summaries alone busting the cap do not
      // stop classification early: the counts stay exact (within
      // the hash budget) and the sheet's stale toggle can still
      // exclude them and generate only the new ones.
      category = SummaryBatchCategory.unclassified;
      truncated = true;
    } else {
      hashes++;
      if (summary.isStaleFor(document)) {
        category = includeStale
            ? SummaryBatchCategory.generateStale
            : SummaryBatchCategory.skipStaleExcluded;
      } else {
        category = SummaryBatchCategory.skipUpToDate;
      }
    }
    entries.add(SummaryBatchPlanEntry(document, category));
  }
  return SummaryBatchPlan(entries, truncated: truncated);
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
  // Arithmetic, not splitting: this runs on the UI thread for the
  // confirmation line, and actually chunking hundreds of selected
  // documents to count the pieces froze the sheet it was informing.
  var passes = 0;
  for (final document in documents) {
    final length = document.content.length;
    final chunks = length <= chunkChars
        ? 1
        : (length + chunkChars - 1) ~/ chunkChars;
    passes += chunks <= 1 ? 1 : chunks + 1;
  }
  return passes;
}
