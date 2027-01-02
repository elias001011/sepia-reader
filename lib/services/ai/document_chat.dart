import '../../models/document_ai_chat.dart';
import '../../models/library_document.dart';
import 'gemini_summary_client.dart';

export '../../models/document_ai_chat.dart'
    show aiChatMaxExcerptChars, aiChatMaxQuestionChars, capAiChatText;

/// Structured marker the model appends when it cannot answer from the
/// context it was given and more documents could help. The app strips it
/// from the saved/displayed answer and turns it into a button.
const aiChatNeedsContextMarker = '[[NEEDS_CONTEXT]]';

/// Structured marker the model appends when the material it received
/// (a referenced passage with its surroundings, extracts, or a summary)
/// is not enough and the full document could answer. Same protocol as
/// [aiChatNeedsContextMarker]: stripped everywhere, turned into a
/// "send the full document" button that re-asks the last question.
const aiChatNeedsFullDocumentMarker = '[[NEEDS_FULL_DOCUMENT]]';

/// Removes [marker] from [raw], including a Markdown wrapper glued
/// around it alone (`**[[NEEDS_FULL_DOCUMENT]]**`): removing only the
/// marker there left a visible `****` in the saved answer. A wrapper
/// pair that also wraps prose is left alone — only the marker goes.
String stripAiChatMarker(String raw, String marker) {
  final escaped = RegExp.escape(marker);
  return raw
      .replaceAll(RegExp('(\\*\\*|__|\\*|_|~~|`)\\s*$escaped\\s*\\1'), '')
      .replaceAll(marker, '')
      // An emphasis pair emptied by the removal above (`****` and
      // friends) is protocol debris, never prose.
      .replaceAll(RegExp(r'\*\*\*\*|____|~~~~'), '');
}

/// Splits a raw model answer into the text to show and whether it asked
/// for additional context.
///
/// Real models do not follow the "marker alone on the final line"
/// instruction reliably: in the field it came glued to the end of the
/// last paragraph ("...meia-noite. [[NEEDS_CONTEXT]]"), leaked into
/// the saved/displayed text, and then rode along in the history of
/// every later prompt, teaching the model to append it again. So the
/// marker is stripped wherever it appears — it is protocol, never
/// prose — and it only becomes a request for context when it trails
/// an answer that actually says it could not answer. A model that
/// answered and appended the marker anyway (the common case) does not
/// get a context button it does not need.
({String text, bool needsContext, bool needsFullDocument}) parseAiChatAnswer(
  String raw,
) {
  final trimmed = raw.trim();
  bool trailing(String marker) =>
      RegExp('${RegExp.escape(marker)}[\\s.!?\\])}*_~`]*\$').hasMatch(trimmed);
  final text =
      stripAiChatMarker(
            stripAiChatMarker(trimmed, aiChatNeedsContextMarker),
            aiChatNeedsFullDocumentMarker,
          )
          .replaceAll(RegExp(r'[ \t]+\n'), '\n')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
  final admitted = _saysItCouldNotAnswer(text);
  return (
    text: text,
    needsContext: trailing(aiChatNeedsContextMarker) && admitted,
    needsFullDocument: trailing(aiChatNeedsFullDocumentMarker) && admitted,
  );
}

/// Whether [text] admits the answer was not in the material. The
/// marker alone is not trusted: models append it after full answers.
bool _saysItCouldNotAnswer(String text) {
  if (text.isEmpty) return true;
  // Only the tail counts, and only phrases tied to missing
  // information: "ela não está em casa porque..." is a full answer,
  // not an admission, however the marker ended up appended to it.
  final tail = text.length > 400 ? text.substring(text.length - 400) : text;
  final lower = tail.toLowerCase();
  const admissions = [
    'não sei',
    'nao sei',
    'não consta',
    'não há informação',
    'não há informações',
    'não tenho essa informação',
    'não tenho informações suficientes',
    'não tenho informação suficiente',
    'informações insuficientes',
    'informação insuficiente',
    'não há informações suficientes',
    'não há dados suficientes',
    'dados insuficientes para',
    'não dá para saber',
    'não foi mencionado',
    'não foi mencionada',
    'não é mencionado',
    'não é mencionada',
    'não está no documento',
    'não está no texto',
    'não está no episódio',
    'não está no material',
    'o documento não diz',
    'o texto não diz',
    'não foi possível responder',
    'não consigo responder',
    'do not know',
    "don't know",
    'not in the document',
    'not mentioned',
    'no information',
    'cannot answer',
    "can't answer",
    'no lo sé',
    'no se menciona',
    'não é possível saber',
    'não consigo saber',
    'não dá pra saber',
    'não tenho como saber',
    'não é possível responder',
    'não encontrei',
    'nao encontrei',
    'não aparece no trecho',
    'nao aparece no trecho',
    'não há menção',
    'nao ha mencao',
    'sem informação',
    'sem informacao',
    'material fornecido não',
    'trecho fornecido não',
    'não foi suficiente',
    'insuficiente para responder',
    'not enough information',
    'insufficient information',
    'not enough data',
    'insufficient to answer',
    'cannot tell from',
    "can't tell from",
  ];
  return admissions.any(lower.contains);
}

/// Character budget for one chat prompt, by provider. Gemini's
/// context window is far larger than a summary chunk: the old 100k
/// budget meant a ~90k episode plus any history/attachments no
/// longer fit whole, so questions were answered from the saved
/// summary or from extracts — the model visibly did not know the
/// episode it was being asked about. 600k characters (~150-200k
/// tokens) keeps whole episodes in the prompt with room to spare
/// inside the default model's window; a local model gets its catalog
/// chunk, sized for its 8K-token context. Note the Gemini budget
/// assumes the default model's window; a custom model with a much
/// smaller window can reject very long prompts.
int aiChatBudgetChars({required bool local, int localChunkChars = 14000}) =>
    local ? localChunkChars : 600000;

/// How much of the budget attached summaries may occupy. The main
/// document is the point of the chat; summaries of other documents are
/// supporting context and must not crowd it out.
int aiChatAttachmentBudgetChars(int budgetChars) =>
    (budgetChars * 0.4).round().clamp(0, 80000);

/// The fixed instruction/labels overhead of a chat prompt, measured
/// once from the real prompt skeleton (the excerpt variant carries
/// the longest instruction, the escalation protocol) instead of
/// guessed, so budgets hold by construction.
final int aiChatPromptSkeletonChars = aiChatPrompt(
  title: '',
  localeTag: 'pt-BR',
  mainContext: '',
  mainIsSummary: false,
  mainIsExcerpt: true,
  attachments: const [],
  history: const [],
  question: '',
).length;

/// Whether the full document could actually be sent on escalation:
/// it must fit the budget next to the instruction skeleton, the
/// question and the referenced passage. Offering the escalation
/// marker (or its button) when this is false loops extracts ->
/// marker -> extracts for a document that never fits. The passage's
/// surroundings are not counted: the escalation discards them as
/// duplication inside the full document, so discounting them here
/// would refuse documents the escalation send itself fits. History
/// and attachments are not counted either: on escalation they give
/// way before the document does.
bool aiChatEscalationPossible({
  required int documentChars,
  required int budgetChars,
  int titleChars = 0,
  int questionChars = 0,
  int excerptChars = 0,
}) =>
    documentChars <=
    budgetChars -
        aiChatPromptSkeletonChars -
        titleChars.clamp(0, 200) -
        // The send caps question/excerpt at 30%/20% of the budget;
        // counting their raw saved lengths here refused documents
        // the escalation send itself fits (local budgets).
        questionChars.clamp(0, (budgetChars * 0.3).round()) -
        excerptChars.clamp(0, (budgetChars * 0.2).round()) -
        500;

/// Caps for the extraction path: a model that keeps returning
/// extracts as large as its parts must not loop rounds (each one
/// paid, on Gemini) forever, and a huge document must not fan out
/// into hundreds of extraction calls for one question. Past the
/// caps the answer is built from what was extracted (sampled across
/// the document when parts had to be left out), truncated to fit.
const aiChatMaxExtractionRounds = 3;
const aiChatMaxExtractionCalls = 48;

/// Outcome of fitting chosen documents' summaries into the budget.
class AiChatContextPlan {
  const AiChatContextPlan({
    required this.attachments,
    required this.overBudgetTitles,
    required this.alreadyAttachedTitles,
    this.unavailableTitles = const [],
  });

  /// Summaries that fit and should be attached.
  final List<AiChatContextAttachment> attachments;

  /// Chosen documents whose summary did not fit. Nothing is truncated:
  /// the user is told these were left out.
  final List<String> overBudgetTitles;

  /// Chosen documents already attached to this chat.
  final List<String> alreadyAttachedTitles;

  /// Chosen documents that vanished (deleted/edited) while their
  /// summary was being generated. Reported separately from the budget
  /// so the user is not told a size story about a missing document.
  final List<String> unavailableTitles;
}

/// Fits [chosen] documents' summaries into [budgetChars], on top of the
/// [alreadyAttachedChars] the chat already carries. Every chosen
/// document must already have a summary in [summaryTextByDocumentId] —
/// generating missing ones is the caller's job, before planning.
AiChatContextPlan planAiChatContext({
  required List<LibraryDocument> chosen,
  required Map<String, String> summaryTextByDocumentId,
  required Set<String> alreadyAttachedIds,
  required int alreadyAttachedChars,
  required int budgetChars,
  required DateTime now,
  Set<String> unavailableIds = const {},
}) {
  final attachments = <AiChatContextAttachment>[];
  final overBudget = <String>[];
  final already = <String>[];
  final unavailable = <String>[];
  var used = alreadyAttachedChars;
  for (final document in chosen) {
    if (unavailableIds.contains(document.id)) {
      unavailable.add(document.title);
      continue;
    }
    if (alreadyAttachedIds.contains(document.id)) {
      already.add(document.title);
      continue;
    }
    final summary = summaryTextByDocumentId[document.id];
    if (summary == null || summary.trim().isEmpty) {
      // No summary, no attachment — and never the full text instead.
      overBudget.add(document.title);
      continue;
    }
    final cost = aiChatAttachmentChars(
      title: document.title,
      summaryText: summary,
    );
    if (used + cost > budgetChars) {
      overBudget.add(document.title);
      continue;
    }
    used += cost;
    attachments.add(
      AiChatContextAttachment(
        documentId: document.id,
        title: document.title,
        summaryText: summary,
        attachedAt: now,
      ),
    );
  }
  return AiChatContextPlan(
    attachments: attachments,
    overBudgetTitles: overBudget,
    alreadyAttachedTitles: already,
    unavailableTitles: unavailable,
  );
}

/// The fixed instruction for chat answers: only the supplied context,
/// admit not knowing, and ask for more context with the marker instead
/// of guessing.
String aiChatPrompt({
  required String title,
  required String localeTag,
  required String mainContext,
  required bool mainIsSummary,
  bool mainIsExtracts = false,
  bool mainIsExcerpt = false,
  bool allowFullEscalation = true,
  required List<AiChatContextAttachment> attachments,
  required List<AiChatMessage> history,
  required String question,
  String? excerpt,
  String? excerptContext,
}) {
  final parts = aiChatPromptParts(
    title: title,
    localeTag: localeTag,
    mainContext: mainContext,
    mainIsSummary: mainIsSummary,
    mainIsExtracts: mainIsExtracts,
    mainIsExcerpt: mainIsExcerpt,
    allowFullEscalation: allowFullEscalation,
    attachments: attachments,
    history: history,
    question: question,
    excerpt: excerpt,
    excerptContext: excerptContext,
  );
  return parts.prefix + parts.suffix;
}

/// The chat prompt split at the point where the reusable material ends:
/// [prefix] is the instruction, the document (or excerpt/extracts) and
/// the attached summaries — identical across questions about the same
/// document, so a provider context cache can hold it — and [suffix] is
/// the conversation and the question, which change every time. The
/// large shared part also comes first, which is what implicit provider
/// caching keys on when explicit caching is unavailable.
({String prefix, String suffix}) aiChatPromptParts({
  required String title,
  required String localeTag,
  required String mainContext,
  required bool mainIsSummary,
  bool mainIsExtracts = false,
  bool mainIsExcerpt = false,
  bool allowFullEscalation = true,
  required List<AiChatContextAttachment> attachments,
  required List<AiChatMessage> history,
  required String question,
  String? excerpt,
  String? excerptContext,
}) {
  final isFullDocument = !mainIsSummary && !mainIsExtracts && !mainIsExcerpt;
  final buffer = StringBuffer()
    ..writeln(
      'You answer questions about a document, using ONLY the document '
      'and the additional summaries provided below. Answer in the '
      'language identified by the BCP 47 tag "$localeTag", even if the '
      'document is in another language. Use simple Markdown.',
    )
    ..writeln()
    ..writeln(
      'Answer the question directly from the material. Questions '
      'about motivation, meaning or interpretation ("why did she do '
      'that?") should get your best reading grounded in the text — '
      'actions, dialogue and context — labelled as interpretation '
      'when it is not stated outright; do not refuse just because '
      'the motive is not spelled out. Never invent facts, names, '
      'dates or events that are not in the material. '
      '${isFullDocument || !allowFullEscalation ? '' : 'You did NOT receive the full document: '
                'only part of it is provided below. If that part is not '
                'enough to answer with grounding — the scene, motive or '
                'fact asked about is probably elsewhere in the document — '
                'say clearly that you do not know from the material '
                'provided and end your reply with a final line containing '
                'exactly $aiChatNeedsFullDocumentMarker and nothing else '
                'on that line, so the user can send the full document. '
                'Use it only when you genuinely cannot answer from what '
                'you received, never after answering. '}'
      'Only if you genuinely cannot answer because the information '
      'is missing from everything provided AND other documents (for '
      'example earlier parts of a story) could plausibly contain it, '
      'say clearly that you do not know and end your reply with a '
      'final line containing exactly $aiChatNeedsContextMarker and '
      'nothing else on that line. If you answered the question, '
      'even partially, do NOT append either marker. Never mention '
      'the markers in your reply.',
    )
    ..writeln()
    ..writeln(
      mainIsExcerpt
          ? 'Only the passage the user pointed at, with the area '
                'around it, is provided below instead of the full '
                'document.'
          : mainIsExtracts
          ? 'The document is long, so passages extracted from it for '
                'this question are provided instead of the full text.'
          : mainIsSummary
          ? 'The document is long, so its saved summary is provided '
                'instead of the full text.'
          : 'The full document is provided below.',
    )
    ..writeln()
    ..writeln('Document title: $title')
    ..writeln()
    ..writeln(
      mainIsExcerpt
          ? '--- Passage and its surroundings ---'
          : mainIsExtracts
          ? '--- Extracts from the document ---'
          : mainIsSummary
          ? '--- Document summary ---'
          : '--- Document ---',
    )
    ..writeln(mainContext);
  for (final attachment in attachments) {
    buffer
      ..writeln()
      ..writeln(
        '--- Summary of another document the user attached: '
        '"${capAiChatText(attachment.title, 200)}" ---',
      )
      ..writeln(attachment.summaryText);
  }
  final prefix = buffer.toString();
  buffer.clear();
  if (history.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('--- Conversation so far ---');
    for (final message in history) {
      switch (message.role) {
        case AiChatRole.user:
          buffer.writeln('User: ${message.text}');
          if (message.excerpt != null && message.excerpt!.isNotEmpty) {
            buffer.writeln('(about this passage: "${message.excerpt}")');
          }
        case AiChatRole.assistant:
          // Saved answers from before the markers were stripped on
          // parse still carry them; never feed them back, or the
          // model learns to append them to every answer.
          buffer.writeln('Assistant: ${parseAiChatAnswer(message.text).text}');
        case AiChatRole.context:
          buffer.writeln(
            '(The user attached summaries of: '
            '${_contextTitlesText(message.contextTitles)}.)',
          );
      }
    }
  }
  buffer
    ..writeln()
    ..writeln('--- Question ---');
  if (excerpt != null && excerpt.trim().isNotEmpty) {
    buffer
      ..writeln('The user is asking about this passage of the document:')
      ..writeln('"""')
      ..writeln(excerpt.trim())
      ..writeln('"""')
      ..writeln();
    if (excerptContext != null && excerptContext.trim().isNotEmpty) {
      buffer
        ..writeln(
          'The area around that passage in the document (the passage '
          'itself is inside it), so the question can be answered with '
          'its immediate context:',
        )
        ..writeln('"""')
        ..writeln(excerptContext.trim())
        ..writeln('"""')
        ..writeln();
    }
  }
  buffer.write(question.trim());
  return (prefix: prefix, suffix: buffer.toString());
}

/// Attached titles as they appear in the prompt: each one capped like
/// the main and attachment titles, so a giant imported name cannot eat
/// the history budget (or escape it) through a context note.
String _contextTitlesText(List<String> titles) =>
    titles.map((title) => capAiChatText(title, 200)).join(', ');

/// [titles] cut so their joined prompt form fits [maxChars]: whole
/// titles first, the last one truncated, the rest dropped. Only the
/// prompt copy is cut; the saved chat keeps the full titles.
List<String> _capContextTitles(List<String> titles, int maxChars) {
  if (maxChars <= 0) return const [];
  final kept = <String>[];
  var used = 0;
  for (final title in titles) {
    final capped = capAiChatText(title, 200);
    final separator = kept.isEmpty ? 0 : 2;
    if (used + separator + capped.length <= maxChars) {
      kept.add(capped);
      used += separator + capped.length;
      continue;
    }
    final room = maxChars - used - separator;
    if (room > 0) kept.add(capAiChatText(capped, room));
    break;
  }
  return kept;
}

/// Keeps the most recent history that fits [maxChars], oldest first.
/// A long chat must not push the document itself out of the prompt —
/// not even through a single message with a giant referenced passage:
/// if the newest message alone overflows, it is kept truncated rather
/// than whole, so the result never exceeds [maxChars] by more than the
/// per-message label allowance counted here.
List<AiChatMessage> capAiChatHistory(
  List<AiChatMessage> history, {
  required int maxChars,
}) {
  if (maxChars <= 0) return const [];
  int sizeOf(AiChatMessage message) =>
      (message.role == AiChatRole.context ? 0 : message.text.length) +
      (message.excerpt?.length ?? 0) +
      _contextTitlesText(message.contextTitles).length +
      32;
  var used = 0;
  final kept = <AiChatMessage>[];
  for (final message in history.reversed) {
    final size = sizeOf(message);
    if (used + size > maxChars) {
      if (kept.isEmpty) {
        // Keep the newest message, cut to fit: excerpt first (it is a
        // pointer into the document), then the attached titles and
        // the text share what is left — the titles used to ride
        // along whole and blow the cap this function promises.
        final room = (maxChars - 32).clamp(0, maxChars);
        final excerpt = message.excerpt == null
            ? null
            : capAiChatText(message.excerpt!, (room ~/ 3).clamp(0, room));
        final afterExcerpt = room - (excerpt?.length ?? 0);
        final titles = _capContextTitles(
          message.contextTitles,
          message.contextTitles.isEmpty ? 0 : afterExcerpt ~/ 2,
        );
        final textRoom = afterExcerpt - _contextTitlesText(titles).length;
        kept.add(
          AiChatMessage(
            id: message.id,
            role: message.role,
            text: capAiChatText(message.text, textRoom.clamp(0, room)),
            excerpt: excerpt,
            needsContext: message.needsContext,
            needsFullDocument: message.needsFullDocument,
            provider: message.provider,
            model: message.model,
            contextTitles: titles,
            createdAt: message.createdAt,
          ),
        );
      }
      break;
    }
    used += size;
    // A kept note carries its titles capped, like the prompt renders
    // them: the raw titles escaping in the returned history is what
    // let them blow the budget downstream.
    kept.add(
      message.contextTitles.any((title) => title.length > 200)
          ? AiChatMessage(
              id: message.id,
              role: message.role,
              text: message.text,
              excerpt: message.excerpt,
              needsContext: message.needsContext,
              needsFullDocument: message.needsFullDocument,
              provider: message.provider,
              model: message.model,
              contextTitles: [
                for (final title in message.contextTitles)
                  capAiChatText(title, 200),
              ],
              createdAt: message.createdAt,
            )
          : message,
    );
  }
  return kept.reversed.toList(growable: false);
}

/// The area around [excerpt] in [content]: neighbouring paragraphs
/// up to [maxChars] total, passage included. A referenced passage
/// sent dry ("Ele arrancou a folha.") gives the model nothing to
/// interpret it with when the document itself does not fit whole —
/// and even when it does, the surroundings point at where to look.
/// Returns null when the passage is not found verbatim (edited since
/// it was selected); the excerpt alone still goes in the prompt.
///
/// Known limitation: the selection carries no offset, so a passage
/// that occurs more than once gets the surroundings of its first
/// occurrence, which may not be the one the user pointed at.
String? excerptSurroundings(
  String content,
  String excerpt, {
  required int maxChars,
}) {
  final needle = excerpt.trim();
  if (needle.isEmpty || maxChars <= needle.length) return null;
  var index = content.indexOf(needle);
  if (index < 0 && needle.length > 80) {
    index = content.indexOf(needle.substring(0, 80));
  }
  if (index < 0) {
    // Reading selections arrive as plainText without Markdown markers
    // (**bold**, *italic*, links). Match the first several words tolerating
    // inline Markdown punctuation between them.
    final words = RegExp(r'[\p{L}\p{N}]+', unicode: true)
        .allMatches(needle)
        .map((m) => m.group(0)!)
        .take(6)
        .toList(growable: false);
    if (words.length >= 3) {
      final pattern = RegExp(
        words.map(RegExp.escape).join(r'[^\p{L}\p{N}]{1,16}'),
        unicode: true,
      );
      index = pattern.firstMatch(content)?.start ?? -1;
    }
  }
  if (index < 0) return null;
  final room = maxChars - needle.length;
  var start = (index - room ~/ 2).clamp(0, content.length);
  var end = (index + needle.length + (room - room ~/ 2)).clamp(
    0,
    content.length,
  );
  // Snap an edge to a paragraph boundary only when one sits near
  // that edge; snapping to the nearest boundary anywhere in the
  // window would cut the very neighbouring paragraphs this exists
  // to include.
  if (start > 0) {
    final boundary = content.indexOf('\n\n', start);
    if (boundary >= 0 && boundary < start + 200 && boundary < index) {
      start = boundary + 2;
    }
  }
  if (end < content.length) {
    final boundary = content.lastIndexOf('\n\n', end);
    if (boundary > end - 200 && boundary > index + needle.length) {
      end = boundary;
    }
  }
  final surroundings = content.substring(start, end).trim();
  return surroundings.length > needle.length ? surroundings : null;
}

/// Answers [question] about [document] through [generate] (one prompt
/// in, one answer out), without ever building a prompt above
/// [budgetChars] — whichever provider is answering now, even if the
/// chat's attachments were budgeted under a roomier one:
///
/// - attachments are re-fitted to this budget (whole summaries only;
///   the ones left out are reported through [onAttachmentsDropped],
///   never silently truncated);
/// - the referenced passage and the question are capped;
/// - history is capped, excerpts included;
/// - a referenced passage sends the passage with a generous area
///   around it instead of the whole document (the model can escalate
///   to the full document with its marker when that is not enough),
///   unless [forceFullDocument] — the escalation itself;
/// - otherwise the full document when it fits next to all that;
/// - on a small (local) budget, its saved summary when that fits —
///   extraction there means many on-device generations;
/// - otherwise, extraction passes over document parts (the same
///   chunking summaries use), then a final answer from the extracts
///   with the saved summary as overview when there is one.
///
/// [summaryText] must be the document's current saved summary or null:
/// the caller checks staleness (`isStaleFor`) and passes null for a
/// stale summary, so this falls back to extraction instead of
/// answering from an older version in silence.
///
/// Returns the raw answer; the caller parses the needs-context marker.
Future<String> answerDocumentQuestion({
  required LibraryDocument document,
  required String? summaryText,
  required List<AiChatContextAttachment> attachments,
  required List<AiChatMessage> history,
  required String question,
  String? excerpt,
  required String localeTag,
  required int budgetChars,
  required Future<String> Function(String prompt) generate,

  /// Optional provider path that can cache the reusable prompt prefix
  /// (instruction + full document + attachments) between questions.
  /// Only used when the full document is what goes in the prompt.
  Future<String> Function(String prefix, String suffix)? generateWithPrefix,

  /// Send the full document even for a passage question: the user
  /// accepted the model's escalation request.
  bool forceFullDocument = false,

  /// Optional batch path for the extraction passes: a local model loads
  /// once for the whole round instead of once per part.
  Future<List<String>> Function(List<String> prompts)? generateBatch,
  void Function(int done, int total)? onProgress,

  /// Titles of attached summaries left out of this prompt because they
  /// do not fit the current provider's budget. They stay attached to
  /// the chat; only this answer goes without them, and the user is
  /// told instead of the context quietly shrinking.
  void Function(List<String> titles)? onAttachmentsDropped,
}) async {
  if (document.content.trim().isEmpty && (summaryText ?? '').trim().isEmpty) {
    throw const SummaryException(SummaryFailure.emptyDocument);
  }
  final cappedExcerpt = (excerpt?.trim().isEmpty ?? true)
      ? null
      : capAiChatText(
          excerpt!.trim(),
          aiChatMaxExcerptChars.clamp(0, (budgetChars * 0.2).round()),
        );
  final cappedQuestion = capAiChatText(
    question.trim(),
    aiChatMaxQuestionChars.clamp(0, (budgetChars * 0.3).round()),
  );

  // Surroundings of the referenced passage, with their own explicit
  // budget: generous on Gemini, modest on a local model, always
  // reserved before the main document is fitted.
  var excerptMode = cappedExcerpt != null && !forceFullDocument;
  var excerptContext = cappedExcerpt == null
      ? null
      : excerptSurroundings(
          document.content,
          cappedExcerpt,
          // In excerpt mode the surroundings ARE the main context, so
          // they get a real budget; next to a full document they are
          // only a pointer and stay modest.
          maxChars: excerptMode
              ? (budgetChars * 0.25).round().clamp(1500, 60000)
              : (budgetChars * 0.05).round().clamp(1500, 16000),
        );

  // The fixed instruction/labels overhead, measured from the real
  // prompt skeleton instead of guessed, so the budget holds by
  // construction rather than by approximation.
  final promptTitle = capAiChatText(document.title, 200);
  final skeletonChars = aiChatPromptSkeletonChars + promptTitle.length;

  int attachmentChars(AiChatContextAttachment attachment) =>
      aiChatAttachmentChars(
        title: attachment.title,
        summaryText: attachment.summaryText,
      );
  int historyChars(List<AiChatMessage> messages) => messages.fold(
    0,
    (total, message) =>
        total +
        (message.role == AiChatRole.context ? 0 : message.text.length) +
        (message.excerpt?.length ?? 0) +
        _contextTitlesText(message.contextTitles).length +
        48,
  );

  // Re-fit attachments to the current provider: a chat budgeted under
  // Gemini must not overflow a local model's context later.
  final attachmentBudget = aiChatAttachmentBudgetChars(budgetChars);
  final fittedAttachments = <AiChatContextAttachment>[];
  final droppedTitles = <String>[];
  var fittedAttachmentChars = 0;
  for (final attachment in attachments) {
    final size = attachmentChars(attachment);
    if (fittedAttachmentChars + size <= attachmentBudget) {
      fittedAttachments.add(attachment);
      fittedAttachmentChars += size;
    } else {
      droppedTitles.add(attachment.title);
    }
  }

  var historyCap = (budgetChars * 0.15).round().clamp(1000, 12000);
  var cappedHistory = capAiChatHistory(history, maxChars: historyCap);

  int reservedChars() =>
      skeletonChars +
      fittedAttachmentChars +
      historyChars(cappedHistory) +
      cappedQuestion.length +
      (cappedExcerpt?.length ?? 0) +
      (excerptContext?.length ?? 0) +
      500;

  // Guarantee real room for the document itself: shrink history first,
  // then drop attachments from the end (reported, not truncated).
  final minMainChars = (budgetChars * 0.25).round();
  while (budgetChars - reservedChars() < minMainChars &&
      cappedHistory.isNotEmpty) {
    historyCap = (historyCap * 0.6).floor();
    if (historyCap < 200) {
      cappedHistory = const [];
      break;
    }
    cappedHistory = capAiChatHistory(history, maxChars: historyCap);
  }
  while (budgetChars - reservedChars() < minMainChars &&
      fittedAttachments.isNotEmpty) {
    final dropped = fittedAttachments.removeLast();
    fittedAttachmentChars -= attachmentChars(dropped);
    droppedTitles.add(dropped.title);
  }
  if (droppedTitles.isNotEmpty) {
    onAttachmentsDropped?.call(droppedTitles);
  }
  var mainBudget = (budgetChars - reservedChars()).clamp(0, budgetChars);
  // When the document fits whole, the surroundings are pure
  // duplication (and reserving them could push a borderline document
  // into extraction): the passage alone points at where to look.
  // Do not gate the small-document bypass on excerptContext != null:
  // a formatted Markdown selection that fails verbatim matching in a
  // short document still benefits from sending the whole document.
  final surroundingsLen = excerptContext?.length ?? 0;
  if (document.content.length <= mainBudget + surroundingsLen &&
      (!excerptMode || document.content.length <= 30000)) {
    mainBudget += surroundingsLen;
    excerptContext = null;
    excerptMode = false;
  }
  if (forceFullDocument) {
    // Escalation sends the full document, which already contains
    // the surroundings: keeping them under the question would send
    // that stretch twice and could push a borderline document into
    // extraction. Discard and recalculate before anything else
    // gives way.
    excerptContext = null;
    mainBudget = (budgetChars - reservedChars()).clamp(0, budgetChars);
    if (document.content.length > mainBudget) {
      // Escalation means the full document, not another round of
      // extracts: history and attachments give way before it does.
      cappedHistory = const [];
      while (fittedAttachments.isNotEmpty &&
          document.content.length > budgetChars - reservedChars()) {
        final dropped = fittedAttachments.removeLast();
        fittedAttachmentChars -= attachmentChars(dropped);
        droppedTitles.add(dropped.title);
      }
      if (droppedTitles.isNotEmpty) {
        onAttachmentsDropped?.call(droppedTitles);
      }
      mainBudget = (budgetChars - reservedChars()).clamp(0, budgetChars);
    }
  }
  // The escalation marker is only offered when the full document
  // could actually be sent next — next to the passage, not just
  // the question: offering it for a document that never fits would
  // loop extracts -> marker -> extracts. An escalation already in
  // flight never re-offers it either.
  final canEscalate =
      !forceFullDocument &&
      aiChatEscalationPossible(
        documentChars: document.content.length,
        budgetChars: budgetChars,
        titleChars: promptTitle.length,
        questionChars: cappedQuestion.length,
        excerptChars: cappedExcerpt?.length ?? 0,
      );

  Future<String> ask(
    String mainContext, {
    required bool mainIsSummary,
    bool mainIsExtracts = false,
    bool mainIsExcerpt = false,
  }) async {
    onProgress?.call(0, 1);
    final parts = aiChatPromptParts(
      title: promptTitle,
      localeTag: localeTag,
      mainContext: mainContext,
      mainIsSummary: mainIsSummary,
      mainIsExtracts: mainIsExtracts,
      mainIsExcerpt: mainIsExcerpt,
      allowFullEscalation: canEscalate,
      attachments: fittedAttachments,
      history: cappedHistory,
      question: cappedQuestion,
      excerpt: cappedExcerpt,
      // In excerpt mode the surroundings are the main context above;
      // repeating them under the question would send them twice.
      excerptContext: mainIsExcerpt ? null : excerptContext,
    );
    final isFullDocument = !mainIsSummary && !mainIsExtracts && !mainIsExcerpt;
    final raw = isFullDocument && generateWithPrefix != null
        ? await generateWithPrefix(parts.prefix, parts.suffix)
        : await generate(parts.prefix + parts.suffix);
    // An unsolicited escalation marker must not become a button:
    // when escalation was never offered (the document never fits,
    // or this already was the escalation) or the full document is
    // what was just sent, there is nothing more to escalate to.
    if (!canEscalate || isFullDocument) {
      return stripAiChatMarker(raw, aiChatNeedsFullDocumentMarker);
    }
    return raw;
  }

  if (excerptMode) {
    // Passage + surroundings as the main context. When the passage is
    // no longer found verbatim (edited since selection), the saved
    // summary rides along as overview — never the summary alone
    // pretending to be the passage's area.
    final surroundings = excerptContext;
    if (surroundings != null) {
      return ask(surroundings, mainIsSummary: false, mainIsExcerpt: true);
    }
    final overview = (summaryText?.trim() ?? '');
    return ask(
      overview.isEmpty
          ? cappedExcerpt!
          : '$cappedExcerpt\n\nSaved summary of the document:\n'
                '${capAiChatText(overview, (mainBudget - cappedExcerpt!.length - 40).clamp(0, mainBudget))}',
      mainIsSummary: false,
      mainIsExcerpt: true,
    );
  }

  if (document.content.length <= mainBudget) {
    return ask(document.content, mainIsSummary: false);
  }
  final summary = summaryText?.trim() ?? '';
  if (budgetChars < 30000 &&
      summary.isNotEmpty &&
      summary.length <= mainBudget) {
    return ask(summary, mainIsSummary: true);
  }
  // A document that does not fit whole is answered from targeted
  // extracts below, with the saved summary as overview when there is
  // one. Answering from the summary alone (the old shortcut) lost
  // exactly the passages questions ask about.

  // No fitting summary and the document alone overflows: extract what
  // each part says about the question, then answer from the extracts.
  // Rounds repeat while the extracts themselves overflow, like summary
  // combining, so every prompt — extraction included — fits the budget.
  final extractionOverhead =
      cappedQuestion.length +
      (cappedExcerpt?.length ?? 0) +
      (excerptContext?.length ?? 0) +
      600;
  // Cap the extraction chunk well below the budget: one giant part
  // would come back as one giant extract, truncated from the tail —
  // losing whatever the end of the document said.
  final chunkChars = (budgetChars - extractionOverhead).clamp(1000, 100000);
  var parts = splitSummaryChunks(document.content, maxChars: chunkChars);
  var done = 0;
  var calls = 0;
  var rounds = 0;
  var sampled = false;
  // Bounded work: at most [aiChatMaxExtractionCalls] extraction
  // calls in at most [aiChatMaxExtractionRounds] rounds, however
  // large the document or however verbose the extracts come back.
  // Parts past the call budget are sampled evenly across the
  // document (first and last included) instead of silently taking
  // only its beginning, and the final prompt says so.
  List<String> cappedParts(List<String> all) {
    final allowed = aiChatMaxExtractionCalls - calls;
    if (all.length <= allowed) return all;
    sampled = true;
    if (allowed <= 1) return [all.first];
    // Floor, not round: with the cap just below the part count,
    // rounding lands two samples on the same part and wastes a
    // paid call re-extracting it. The step is above 1 here, so
    // floored indices never repeat, and the last sample is exact.
    return [
      for (var i = 0; i < allowed; i++)
        all[(i * (all.length - 1) / (allowed - 1)).floor()],
    ];
  }

  parts = cappedParts(parts);
  var total = parts.length + 1;
  while (true) {
    rounds++;
    final extractionPrompts = [
      for (var i = 0; i < parts.length; i++)
        'From the document part below, extract only the passages and '
            'facts relevant to answering this question: "$cappedQuestion"'
            '${cappedExcerpt == null ? '' : ' The user is asking about '
                      'this passage: "$cappedExcerpt"'} '
            'Keep names, dates and numbers exact. If this part says '
            'nothing relevant, reply with exactly: NONE\n\n'
            'Document title: $promptTitle, part ${i + 1} of '
            '${parts.length}\n\n---\n${parts[i]}',
    ];
    onProgress?.call(done, total);
    calls += extractionPrompts.length;
    final rawExtracts = generateBatch != null
        ? await generateBatch(extractionPrompts)
        : [for (final prompt in extractionPrompts) await generate(prompt)];
    done += parts.length;
    onProgress?.call(done, total);
    final extracts = [
      for (final extract in rawExtracts)
        if (extract.trim().isNotEmpty && extract.trim().toUpperCase() != 'NONE')
          extract.trim(),
    ];
    final joined = extracts.join('\n\n');
    if (joined.length <= mainBudget ||
        parts.length == 1 ||
        rounds >= aiChatMaxExtractionRounds ||
        calls >= aiChatMaxExtractionCalls) {
      // Past the caps the extracts are truncated to fit below
      // instead of another round being bought.
      onProgress?.call(done, total);
      final overview =
          (summary.isEmpty
              ? ''
              : 'Saved summary of the document:\n'
                    '${capAiChatText(summary, (mainBudget * 0.3).round())}'
                    '\n\nPassages extracted for this question:\n') +
          (sampled
              ? '(Only a capped sample of the document parts was '
                    'extracted; parts of the document were not read '
                    'for this question.)\n\n'
              : '');
      final extractsBudget = (mainBudget - overview.length).clamp(
        0,
        mainBudget,
      );
      final answer = await ask(
        joined.isEmpty && overview.isEmpty
            ? '(No part of the document mentioned anything relevant.)'
            : overview +
                  (joined.isEmpty
                      ? '(No part of the document mentioned anything '
                            'relevant.)'
                      : capAiChatText(joined, extractsBudget)),
        mainIsSummary: true,
        mainIsExtracts: true,
      );
      onProgress?.call(total, total);
      return answer;
    }
    parts = cappedParts(splitSummaryChunks(joined, maxChars: chunkChars));
    total += parts.length;
  }
}
