import '../../models/document_ai_chat.dart';
import '../../models/library_document.dart';
import 'gemini_summary_client.dart';

export '../../models/document_ai_chat.dart'
    show aiChatMaxExcerptChars, aiChatMaxQuestionChars, capAiChatText;

/// Structured marker the model appends when it cannot answer from the
/// context it was given and more documents could help. The app strips it
/// from the saved/displayed answer and turns it into a button.
const aiChatNeedsContextMarker = '[[NEEDS_CONTEXT]]';

/// Splits a raw model answer into the text to show and whether it asked
/// for additional context. Only a marker alone on the final line counts,
/// exactly as the prompt asks for it: a marker quoted or mentioned in
/// the middle of the answer is part of the text, not a request, and
/// stays visible instead of silently turning into a button.
({String text, bool needsContext}) parseAiChatAnswer(String raw) {
  final lines = raw.trimRight().split('\n');
  final needsContext =
      lines.isNotEmpty && lines.last.trim() == aiChatNeedsContextMarker;
  final text = (needsContext ? lines.sublist(0, lines.length - 1) : lines)
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return (text: text, needsContext: needsContext);
}

/// Character budget for one chat prompt, by provider. Gemini gets the
/// same generous chunk the summary uses; a local model gets its catalog
/// chunk, sized for its 8K-token context.
int aiChatBudgetChars({required bool local, int localChunkChars = 14000}) =>
    local ? localChunkChars : 100000;

/// How much of the budget attached summaries may occupy. The main
/// document is the point of the chat; summaries of other documents are
/// supporting context and must not crowd it out.
int aiChatAttachmentBudgetChars(int budgetChars) => (budgetChars * 0.4).round();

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
    if (used + summary.length > budgetChars) {
      overBudget.add(document.title);
      continue;
    }
    used += summary.length;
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
  required List<AiChatContextAttachment> attachments,
  required List<AiChatMessage> history,
  required String question,
  String? excerpt,
}) {
  final buffer = StringBuffer()
    ..writeln(
      'You answer questions about a document, using ONLY the document '
      'and the additional summaries provided below. Answer in the '
      'language identified by the BCP 47 tag "$localeTag", even if the '
      'document is in another language. Use simple Markdown.',
    )
    ..writeln()
    ..writeln(
      'If the answer is not in the provided material, say clearly that '
      'you do not know because it is not in the document — never invent '
      'facts, names, dates or events. If context from other documents '
      '(for example earlier parts of a story) could plausibly contain '
      'the answer, end your reply with a final line containing exactly '
      '$aiChatNeedsContextMarker and nothing else on that line. Only do '
      'that when additional context could actually help; if the '
      'question is unrelated to the material, just say you do not know.',
    )
    ..writeln()
    ..writeln(
      mainIsSummary
          ? 'The document is long, so its saved summary is provided '
                'instead of the full text.'
          : 'The full document is provided below.',
    )
    ..writeln()
    ..writeln('Document title: $title')
    ..writeln()
    ..writeln(mainIsSummary ? '--- Document summary ---' : '--- Document ---')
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
          buffer.writeln('Assistant: ${message.text}');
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
  }
  buffer.write(question.trim());
  return buffer.toString();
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
/// - the full document when it fits next to all that;
/// - its saved summary when the document does not fit but the summary
///   does — an oversized summary is not sent whole either;
/// - otherwise, extraction passes over document parts (the same
///   chunking summaries use), then a final answer from the extracts.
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

  // The fixed instruction/labels overhead, measured from the real
  // prompt skeleton instead of guessed, so the budget holds by
  // construction rather than by approximation.
  final promptTitle = capAiChatText(document.title, 200);
  final skeletonChars = aiChatPrompt(
    title: promptTitle,
    localeTag: localeTag,
    mainContext: '',
    mainIsSummary: false,
    attachments: const [],
    history: const [],
    question: '',
  ).length;

  int attachmentChars(AiChatContextAttachment attachment) =>
      attachment.summaryText.length +
      capAiChatText(attachment.title, 200).length +
      80;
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
      120;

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
  final mainBudget = (budgetChars - reservedChars()).clamp(0, budgetChars);

  Future<String> ask(String mainContext, {required bool mainIsSummary}) {
    onProgress?.call(0, 1);
    return generate(
      aiChatPrompt(
        title: promptTitle,
        localeTag: localeTag,
        mainContext: mainContext,
        mainIsSummary: mainIsSummary,
        attachments: fittedAttachments,
        history: cappedHistory,
        question: cappedQuestion,
        excerpt: cappedExcerpt,
      ),
    );
  }

  if (document.content.length <= mainBudget) {
    return ask(document.content, mainIsSummary: false);
  }
  final summary = summaryText?.trim() ?? '';
  if (summary.isNotEmpty && summary.length <= mainBudget) {
    return ask(summary, mainIsSummary: true);
  }

  // No fitting summary and the document alone overflows: extract what
  // each part says about the question, then answer from the extracts.
  // Rounds repeat while the extracts themselves overflow, like summary
  // combining, so every prompt — extraction included — fits the budget.
  final extractionOverhead =
      cappedQuestion.length + (cappedExcerpt?.length ?? 0) + 600;
  final chunkChars = (budgetChars - extractionOverhead).clamp(
    1000,
    budgetChars,
  );
  var parts = splitSummaryChunks(document.content, maxChars: chunkChars);
  var done = 0;
  var total = parts.length + 1;
  while (true) {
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
    if (joined.length <= mainBudget || parts.length == 1) {
      onProgress?.call(done, total);
      final answer = await ask(
        joined.isEmpty
            ? '(No part of the document mentioned anything relevant.)'
            : capAiChatText(joined, mainBudget),
        mainIsSummary: true,
      );
      onProgress?.call(total, total);
      return answer;
    }
    parts = splitSummaryChunks(joined, maxChars: chunkChars);
    total += parts.length;
  }
}
