import 'document_summary.dart';
import 'syncable.dart';

enum AiChatRole { user, assistant, context }

/// Longest question saved (and sent) as-is; beyond this it is cut with
/// a marker so the prompt budget always holds and a pasted book cannot
/// bloat the saved/synced chat forever.
const aiChatMaxQuestionChars = 8000;

/// Longest passage reference saved with a question. A selection can be
/// half the book; the excerpt is a pointer, not a second document.
const aiChatMaxExcerptChars = 4000;

/// Cuts [text] to [maxChars] with a visible marker, so a capped
/// question/passage never reads as if it ended there on purpose.
String capAiChatText(String text, int maxChars) {
  if (text.length <= maxChars) return text;
  const marker = '\n[…cut to fit the context limit…]';
  if (maxChars <= marker.length) return text.substring(0, maxChars);
  return text.substring(0, maxChars - marker.length) + marker;
}

/// One message in a document's saved AI chat.
///
/// `context` messages are not spoken by anyone: they record that the user
/// attached extra documents (as their summaries) at that point, so the
/// saved conversation explains why later answers know more.
class AiChatMessage {
  const AiChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
    this.excerpt,
    this.needsContext = false,
    this.needsFullDocument = false,
    this.provider,
    this.model,
    this.contextTitles = const [],
  });

  final String id;
  final AiChatRole role;
  final String text;

  /// Passage of the document the user pointed at when asking, saved with
  /// the question so the reference survives reopening the chat.
  final String? excerpt;

  /// The assistant said it could not answer from the available context
  /// and asked for more. The structured marker it used is stripped before
  /// saving; this flag is what turns into the "send more context" button.
  final bool needsContext;

  /// The assistant received only part of the document (a passage with
  /// its surroundings, extracts, or a summary), said it was not
  /// enough, and asked for the full document. Same protocol as
  /// [needsContext]: marker stripped, flag becomes the button.
  final bool needsFullDocument;

  /// Who produced an assistant message: `gemini` or `local`, plus the
  /// model label at the time.
  final String? provider;
  final String? model;

  /// Titles attached by a `context` message.
  final List<String> contextTitles;

  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role.name,
    // Backstop for the cap the controller applies when saving: a
    // question/passage that arrived over sync unbounded still never
    // gets persisted (or re-synced) unbounded from here.
    'text': role == AiChatRole.user
        ? capAiChatText(text, aiChatMaxQuestionChars)
        : text,
    if (excerpt != null)
      'excerpt': capAiChatText(excerpt!, aiChatMaxExcerptChars),
    if (needsContext) 'needsContext': true,
    if (needsFullDocument) 'needsFullDocument': true,
    if (provider != null) 'provider': provider,
    if (model != null) 'model': model,
    if (contextTitles.isNotEmpty) 'contextTitles': contextTitles,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory AiChatMessage.fromJson(Map<String, dynamic> json) {
    final role = AiChatRole.values.firstWhere(
      (role) => role.name == json['role'],
      orElse: () => AiChatRole.user,
    );
    final text = json['text'] as String? ?? '';
    final excerpt = json['excerpt'] as String?;
    return AiChatMessage(
      id: json['id'] as String? ?? '',
      role: role,
      // Answers saved before the needs-context marker was stripped
      // on parse still carry it; clean on load so it leaves the
      // record (and the next sync) instead of living forever.
      text: role == AiChatRole.user
          ? capAiChatText(text, aiChatMaxQuestionChars)
          : text
                .replaceAll('[[NEEDS_CONTEXT]]', '')
                .replaceAll('[[NEEDS_FULL_DOCUMENT]]', '')
                .trimRight(),
      excerpt: excerpt == null
          ? null
          : capAiChatText(excerpt, aiChatMaxExcerptChars),
      needsContext: json['needsContext'] == true,
      needsFullDocument: json['needsFullDocument'] == true,
      provider: json['provider'] as String?,
      model: json['model'] as String?,
      contextTitles: [
        for (final title in (json['contextTitles'] as List? ?? const []))
          if (title is String) title,
      ],
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// What one attached summary costs in the prompt: its text, its
/// title (capped as the prompt renders it) and the label around it.
/// The one account every budget check shares — attach planning used
/// to count the text alone while the answer counted title + label,
/// so an attachment could be accepted and then silently dropped
/// from the very answer it was attached for.
int aiChatAttachmentChars({
  required String title,
  required String summaryText,
}) => summaryText.length + capAiChatText(title, 200).length + 80;

/// Extra context attached to a chat: always another document's saved
/// summary, never its full text — questions about the main document
/// already spend most of the context budget. The summary text is
/// snapshotted so the chat keeps working (and syncing) even if that
/// document is later edited or deleted.
class AiChatContextAttachment {
  const AiChatContextAttachment({
    required this.documentId,
    required this.title,
    required this.summaryText,
    required this.attachedAt,
  });

  final String documentId;
  final String title;
  final String summaryText;
  final DateTime attachedAt;

  Map<String, dynamic> toJson() => {
    'documentId': documentId,
    'title': title,
    'summaryText': summaryText,
    'attachedAt': attachedAt.toUtc().toIso8601String(),
  };

  factory AiChatContextAttachment.fromJson(Map<String, dynamic> json) =>
      AiChatContextAttachment(
        documentId: json['documentId'] as String? ?? '',
        title: json['title'] as String? ?? '',
        summaryText: json['summaryText'] as String? ?? '',
        attachedAt:
            DateTime.tryParse(json['attachedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
}

/// The saved AI chat of one document.
///
/// Like [DocumentSummary], it syncs as its own collection keyed by the
/// document id, so chatting never outranks a content edit made on
/// another device, and deleting the document tombstones the chat too.
class DocumentAiChat implements SyncableRecord {
  const DocumentAiChat({
    required this.documentId,
    required this.messages,
    required this.contextAttachments,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  String get id => documentId;
  final String documentId;
  final List<AiChatMessage> messages;
  final List<AiChatContextAttachment> contextAttachments;
  final DateTime createdAt;
  @override
  final DateTime updatedAt;
  @override
  final DateTime? deletedAt;

  /// Total prompt cost of the attached summaries, for the context
  /// budget — the same account attach planning and the answer use.
  int get attachedContextChars => contextAttachments.fold(
    0,
    (total, attachment) =>
        total +
        aiChatAttachmentChars(
          title: attachment.title,
          summaryText: attachment.summaryText,
        ),
  );

  AiChatMessage? get lastUserMessage {
    for (final message in messages.reversed) {
      if (message.role == AiChatRole.user) return message;
    }
    return null;
  }

  DocumentAiChat copyWith({
    List<AiChatMessage>? messages,
    List<AiChatContextAttachment>? contextAttachments,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) => DocumentAiChat(
    documentId: documentId,
    messages: messages ?? this.messages,
    contextAttachments: contextAttachments ?? this.contextAttachments,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'documentId': documentId,
    // A tombstone never carries the conversation, like documents.
    'messages': isDeleted
        ? const []
        : [for (final message in messages) message.toJson()],
    'contextAttachments': isDeleted
        ? const []
        : [for (final attachment in contextAttachments) attachment.toJson()],
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (deletedAt != null) 'deletedAt': deletedAt!.toUtc().toIso8601String(),
  };

  factory DocumentAiChat.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['createdAt'] as String);
    return DocumentAiChat(
      documentId: json['documentId'] as String? ?? json['id'] as String,
      messages: [
        for (final raw in (json['messages'] as List? ?? const []))
          if (raw is Map)
            AiChatMessage.fromJson(Map<String, dynamic>.from(raw)),
      ],
      contextAttachments: [
        for (final raw in (json['contextAttachments'] as List? ?? const []))
          if (raw is Map)
            AiChatContextAttachment.fromJson(Map<String, dynamic>.from(raw)),
      ],
      createdAt: createdAt,
      updatedAt: switch (json['updatedAt']) {
        final String value => DateTime.tryParse(value) ?? createdAt,
        _ => createdAt,
      },
      deletedAt: switch (json['deletedAt']) {
        final String value => DateTime.tryParse(value),
        _ => null,
      },
    );
  }
}

/// Merges two copies of the same document's chat.
///
/// Unlike the other collections, a chat is not last-writer-wins: two
/// devices asking questions offline both keep their messages, unioned
/// by message id and ordered by creation time, and context attachments
/// union by document. Deletion still wins — a tombstone at least as
/// new as the live copy replaces it whole, so merging never resurrects
/// a deleted conversation. A live copy strictly newer than the
/// tombstone is a chat recreated after deletion and wins — but only
/// with what was written after the deletion: messages and attachments
/// dated at or before the tombstone belong to the deleted conversation
/// and are filtered out, so a stale copy that kept writing (or a merge
/// that unioned them in earlier) cannot smuggle the old chat back
/// inside the new one.
DocumentAiChat mergeDocumentAiChats(DocumentAiChat a, DocumentAiChat b) {
  if (a.isDeleted || b.isDeleted) {
    if (a.isDeleted && b.isDeleted) {
      return a.updatedAt.isAfter(b.updatedAt) ? a : b;
    }
    final deleted = a.isDeleted ? a : b;
    final live = a.isDeleted ? b : a;
    if (!live.updatedAt.isAfter(deleted.updatedAt)) return deleted;
    final deletedAt = deleted.deletedAt ?? deleted.updatedAt;
    return DocumentAiChat(
      documentId: live.documentId,
      messages: [
        for (final message in live.messages)
          if (message.createdAt.isAfter(deletedAt)) message,
      ],
      contextAttachments: [
        for (final attachment in live.contextAttachments)
          if (attachment.attachedAt.isAfter(deletedAt)) attachment,
      ],
      createdAt: live.createdAt,
      updatedAt: live.updatedAt,
    );
  }
  final messagesById = <String, AiChatMessage>{};
  for (final message in [...a.messages, ...b.messages]) {
    messagesById.putIfAbsent(message.id, () => message);
  }
  final messages = messagesById.values.toList()
    ..sort((x, y) {
      final byTime = x.createdAt.compareTo(y.createdAt);
      return byTime != 0 ? byTime : x.id.compareTo(y.id);
    });
  final attachmentsById = <String, AiChatContextAttachment>{};
  for (final attachment in [...a.contextAttachments, ...b.contextAttachments]) {
    final current = attachmentsById[attachment.documentId];
    if (current == null || attachment.attachedAt.isAfter(current.attachedAt)) {
      attachmentsById[attachment.documentId] = attachment;
    }
  }
  return DocumentAiChat(
    documentId: a.documentId,
    messages: messages,
    contextAttachments: attachmentsById.values.toList()
      ..sort((x, y) => x.attachedAt.compareTo(y.attachedAt)),
    createdAt: a.createdAt.isBefore(b.createdAt) ? a.createdAt : b.createdAt,
    updatedAt: a.updatedAt.isAfter(b.updatedAt) ? a.updatedAt : b.updatedAt,
  );
}

/// Merges two copies of the whole chat collection, chat by chat.
List<DocumentAiChat> mergeAiChatCollections(
  Iterable<DocumentAiChat> local,
  Iterable<DocumentAiChat> remote,
) {
  final byId = <String, DocumentAiChat>{};
  for (final chat in [...local, ...remote]) {
    final current = byId[chat.id];
    byId[chat.id] = current == null
        ? chat
        : mergeDocumentAiChats(current, chat);
  }
  return byId.values.toList(growable: false);
}

/// Full-content equality of two chat collections, order aside: a union
/// merge can change a chat without moving its revision, so revision
/// comparison alone cannot tell whether the merged result differs.
/// Compares the persisted form field by field (a tombstone's dropped
/// messages/attachments and the saved caps included) instead of
/// JSON-encoding every conversation on each sync.
bool sameAiChatCollections(
  Iterable<DocumentAiChat> a,
  Iterable<DocumentAiChat> b,
) {
  List<DocumentAiChat> sorted(Iterable<DocumentAiChat> chats) =>
      [...chats]..sort((x, y) {
        final byId = x.id.compareTo(y.id);
        if (byId != 0) return byId;
        final byUpdated = x.updatedAt.compareTo(y.updatedAt);
        return byUpdated != 0 ? byUpdated : x.createdAt.compareTo(y.createdAt);
      });
  final left = sorted(a);
  final right = sorted(b);
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (!_sameAiChat(left[i], right[i])) return false;
  }
  return true;
}

bool _sameAiChat(DocumentAiChat a, DocumentAiChat b) {
  if (a.documentId != b.documentId ||
      a.createdAt.toUtc() != b.createdAt.toUtc() ||
      a.updatedAt.toUtc() != b.updatedAt.toUtc() ||
      a.deletedAt?.toUtc() != b.deletedAt?.toUtc()) {
    return false;
  }
  // A tombstone persists no conversation; whatever either copy still
  // holds in memory is not part of the synced record.
  if (a.isDeleted && b.isDeleted) return true;
  if (a.messages.length != b.messages.length ||
      a.contextAttachments.length != b.contextAttachments.length) {
    return false;
  }
  for (var i = 0; i < a.messages.length; i++) {
    final x = a.messages[i];
    final y = b.messages[i];
    if (x.id != y.id ||
        x.role != y.role ||
        _savedMessageText(x) != _savedMessageText(y) ||
        _savedExcerpt(x) != _savedExcerpt(y) ||
        x.needsContext != y.needsContext ||
        x.needsFullDocument != y.needsFullDocument ||
        x.provider != y.provider ||
        x.model != y.model ||
        x.createdAt.toUtc() != y.createdAt.toUtc() ||
        !_sameStrings(x.contextTitles, y.contextTitles)) {
      return false;
    }
  }
  for (var i = 0; i < a.contextAttachments.length; i++) {
    final x = a.contextAttachments[i];
    final y = b.contextAttachments[i];
    if (x.documentId != y.documentId ||
        x.title != y.title ||
        x.summaryText != y.summaryText ||
        x.attachedAt.toUtc() != y.attachedAt.toUtc()) {
      return false;
    }
  }
  return true;
}

String _savedMessageText(AiChatMessage message) =>
    message.role == AiChatRole.user
    ? capAiChatText(message.text, aiChatMaxQuestionChars)
    : message.text;

String? _savedExcerpt(AiChatMessage message) => message.excerpt == null
    ? null
    : capAiChatText(message.excerpt!, aiChatMaxExcerptChars);

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
